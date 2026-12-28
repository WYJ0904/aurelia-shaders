// =============================================================================
// Aurelia Shaders - Composite Pass 3:
//   1. Karis-Weighted YCoCg Variance-Clipped Temporal Anti-Aliasing (TAA)
//   2. Smooth Adaptive Auto-Exposure Luminance Tracking (stored in colortex7.a)
// =============================================================================

#include "/lib/common.glsl"
#include "/lib/post.glsl"

#ifdef VERTEX_SHADER

out vec2 vTexCoord;

void main() {
    vTexCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    gl_Position = ftransform();
}

#endif

#ifdef FRAGMENT_SHADER

uniform sampler2D colortex0;    // Current frame HDR
uniform sampler2D colortex7;    // Previous frame TAA history (.rgb) + adapted log-lum (.a)
uniform sampler2D depthtex0;

uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferPreviousModelView;
uniform mat4 gbufferPreviousProjection;
uniform vec3 cameraPosition;
uniform vec3 previousCameraPosition;
uniform float viewWidth;
uniform float viewHeight;
uniform float frameTime;
uniform int frameCounter;

in vec2 vTexCoord;

/* RENDERTARGETS: 0,7 */
layout(location = 0) out vec4 outColor;
layout(location = 1) out vec4 outHistory;

// Reversible Reinhard tonemap for flicker-free HDR TAA blending (Karis)
vec3 toTAA(vec3 hdr) {
    return hdr / (1.0 + luminance(max(hdr, vec3(0.0))));
}

vec3 fromTAA(vec3 t) {
    return t / max(1.0 - luminance(t), 1e-4);
}

// Compute center-weighted scene average luminance using cache-coherent 5x5 grid
float estimateSceneLuminance() {
    float lumSum = 0.0;
    float weightSum = 0.0;
    for (int y = 0; y < 5; y++) {
        for (int x = 0; x < 5; x++) {
            vec2 uv = vec2(float(x) + 0.5, float(y) + 0.5) * 0.2;
            vec3 c = max(texture(colortex0, uv).rgb, vec3(0.0));
            float l = luminance(c);
            if (!isnan(l) && !isinf(l)) {
                float w = exp(-dot(uv - 0.5, uv - 0.5) * 3.5);
                lumSum += log2(clamp(l, 0.015, 16.0)) * w;
                weightSum += w;
            }
        }
    }
    return exp2(lumSum / max(weightSum, 1e-4));
}

void main() {
    vec2 invRes = 1.0 / vec2(viewWidth, viewHeight);
    vec3 curHDR = max(texture(colortex0, vTexCoord).rgb, vec3(0.0));

    // Smooth temporal auto-exposure tracking
    float targetLum = estimateSceneLuminance();
    float prevLum = texture(colortex7, vec2(0.5)).a;
    if (frameCounter < 2 || isnan(prevLum) || isinf(prevLum) || prevLum <= 0.001) {
        prevLum = targetLum;
    }
    float adaptSpeed = (targetLum > prevLum) ? 2.8 : 1.6; // Faster bright adaptation, smooth dark adaptation
    float adaptedLum = mix(prevLum, targetLum, saturate(1.0 - exp(-max(frameTime, 0.001) * adaptSpeed)));

    #if TAA_ENABLED == 0
        outColor   = vec4(curHDR, adaptedLum);
        outHistory = vec4(curHDR, adaptedLum);
        return;
    #endif

    // Unjitter current UV and find closest depth in 3x3 neighborhood to eliminate edge ghosting!
    vec2 jitterUV = getTAAJitter(frameCounter, viewWidth, viewHeight) * 0.5;
    vec2 unjitteredUV = clamp(vTexCoord - jitterUV, vec2(0.001), vec2(0.999));

    float closestDepth = 1.0;
    vec2 closestUV = vTexCoord;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            vec2 suv = vTexCoord + vec2(float(dx), float(dy)) * invRes;
            float d = texture(depthtex0, suv).r;
            if (d < closestDepth) {
                closestDepth = d;
                closestUV = suv;
            }
        }
    }

    // Reproject world/feet point to previous frame's screen UV!
    bool isHand = (closestDepth < 0.56);
    vec2 prevUV = vTexCoord;
    if (!isHand) {
        vec3 viewPos = screenToView(vec3(closestUV, closestDepth), gbufferProjectionInverse);
        vec3 feetPos = viewToFeet(viewPos, gbufferModelViewInverse);
        vec3 prevFeet = feetPos + (cameraPosition - previousCameraPosition);
        if (closestDepth >= 0.99999) {
            // Sky reprojects purely by camera rotation (zero translation parallax!)
            prevFeet = feetPos;
        }
        vec4 prevView = gbufferPreviousModelView * vec4(prevFeet, 1.0);
        vec4 prevClip = gbufferPreviousProjection * prevView;
        prevUV = (prevClip.xy / max(prevClip.w, 1e-4)) * 0.5 + 0.5;
    }

    // Check validity of reprojected UV
    bool validHistory = (frameCounter > 2)
                     && all(greaterThanEqual(prevUV, vec2(0.002)))
                     && all(lessThanEqual(prevUV, vec2(0.998)));

    vec3 resolvedHDR = curHDR;
    if (validHistory && !isHand) {
        // Compute 3x3 YCoCg mean & variance in Karis tone-mapped space
        vec3 m1 = vec3(0.0);
        vec3 m2 = vec3(0.0);
        for (int dy = -1; dy <= 1; dy++) {
            for (int dx = -1; dx <= 1; dx++) {
                vec2 suv = clamp(vTexCoord + vec2(float(dx), float(dy)) * invRes, vec2(0.001), vec2(0.999));
                vec3 s = rgbToYCoCg(toTAA(max(texture(colortex0, suv).rgb, vec3(0.0))));
                m1 += s;
                m2 += s * s;
            }
        }
        vec3 mean = m1 / 9.0;
        vec3 stddev = sqrt(max(m2 / 9.0 - mean * mean, vec3(0.0)));
        // Tight variance box eliminates trails & ghosting while preserving smooth edges!
        vec3 boxMin = mean - stddev * 1.15;
        vec3 boxMax = mean + stddev * 1.15;

        vec3 histRaw = max(texture(colortex7, prevUV).rgb, vec3(0.0));
        if (isnan(histRaw.r) || isinf(histRaw.r)) histRaw = curHDR;

        vec3 histYCoCg = rgbToYCoCg(toTAA(histRaw));
        vec3 clampedHist = clipToAABB(histYCoCg, boxMin, boxMax);

        vec3 curTAA  = toTAA(max(texture(colortex0, unjitteredUV).rgb, vec3(0.0)));
        vec3 histTAA = ycocgToRgb(clampedHist);

        // Adaptive blend weight: less history during fast motion to eliminate smearing!
        float velocity = length((prevUV - vTexCoord) * vec2(viewWidth, viewHeight));
        float blend = mix(0.86, 0.55, smoothstep(0.5, 14.0, velocity));
        vec3 blended = mix(curTAA, histTAA, blend);
        resolvedHDR = max(fromTAA(blended), vec3(0.0));
    }

    outColor   = vec4(resolvedHDR, adaptedLum);
    outHistory = vec4(resolvedHDR, adaptedLum);
}

#endif
