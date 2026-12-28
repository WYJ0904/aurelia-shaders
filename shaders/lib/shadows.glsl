#ifndef AURELIA_SHADOWS_GLSL
#define AURELIA_SHADOWS_GLSL

#include "/lib/common.glsl"

// =============================================================================
// Aurelia Shaders - Soft PCSS/Poisson Shadows & Stained Glass Colored Shadows
// =============================================================================

// 24-sample Vogel / Poisson unit disk offsets
const vec2 POISSON_24[24] = vec2[24](
    vec2(-0.613392,  0.617481), vec2( 0.170019, -0.040254), vec2(-0.299417,  0.791925), vec2( 0.645680,  0.493210),
    vec2(-0.651784,  0.717887), vec2( 0.421003,  0.027070), vec2(-0.817194, -0.271096), vec2(-0.705374, -0.668203),
    vec2( 0.977050, -0.108615), vec2( 0.063326,  0.142369), vec2( 0.203528,  0.214331), vec2(-0.667531,  0.326090),
    vec2(-0.098422, -0.295755), vec2(-0.885922,  0.215369), vec2( 0.566637,  0.605213), vec2( 0.039766, -0.396100),
    vec2( 0.751946,  0.453352), vec2( 0.078707, -0.715323), vec2(-0.075838, -0.529344), vec2( 0.724479, -0.580798),
    vec2( 0.222999, -0.215125), vec2(-0.467574, -0.405438), vec2(-0.248268, -0.814753), vec2( 0.354411, -0.887570)
);

// Evaluate filtered shadow visibility (RGB so stained glass casts colored shadows!)
// Returns vec3 visibility in [0, 1]
vec3 sampleSoftShadow(
    sampler2D shadowTex0,
    sampler2D shadowTex1,
    sampler2D shadowColor0,
    vec3 feetPos,
    vec3 flatNormalWorld,
    vec3 lightDirWorld,
    mat4 shadowMV,
    mat4 shadowProj,
    float dither,
    bool isFoliage
) {
    // Smooth fade out near shadowDistance edge to prevent hard cutoff line
    float distHoriz = length(feetPos.xz);
    float edgeFade = 1.0 - smoothstep(shadowDistance * 0.78, shadowDistance * 0.96, distHoriz);
    if (edgeFade <= 0.001) return vec3(1.0);

    float NoL = dot(flatNormalWorld, lightDirWorld);
    if (!isFoliage && NoL < -0.05) return vec3(0.0);

    // Normal-offset bias eliminates shadow acne across slopes without floating contact shadows
    float biasScale = mix(0.08, 0.22, distHoriz / shadowDistance);
    vec3 biasedFeet = feetPos + flatNormalWorld * (biasScale * (1.0 - saturate(NoL) * 0.55));
    if (isFoliage) {
        biasedFeet = feetPos + lightDirWorld * 0.14;
    }

    vec4 shadowView = shadowMV * vec4(biasedFeet, 1.0);
    vec4 shadowClip = shadowProj * shadowView;
    float distortFactor = getShadowDistortFactor(shadowClip.xy);
    vec3 distorted = distortShadowPos(shadowClip.xyz);
    vec3 shadowUV = distorted * 0.5 + 0.5;

    if (any(lessThan(shadowUV.xy, vec2(0.002))) || any(greaterThan(shadowUV.xy, vec2(0.998))) || shadowUV.z >= 0.999) {
        return vec3(1.0);
    }

    float depthBias = (0.00045 + 0.00055 * (1.0 - saturate(NoL))) * distortFactor;
    float refDepth = shadowUV.z - depthBias;

    // Random rotation angle per pixel from temporal IGN (TAA cleans up any micro-noise!)
    float ang = dither * TAU;
    float ca = cos(ang), sa = sin(ang);
    mat2 rot = mat2(ca, -sa, sa, ca);

    // Base penumbra radius in shadow UV space (contact-hardening blocker search on HIGH/ULTRA!)
    float texelSize = 1.0 / float(shadowMapResolution);
    float filterRadius = texelSize * mix(1.8, 3.2, 1.0 / max(distortFactor, 0.35)) * SHADOW_SOFTNESS;

    #if SHADOW_QUALITY >= 2
        // Fast 4-tap PCSS blocker search for realistic contact-hardening soft shadows
        float avgBlocker = 0.0;
        float blockerCount = 0.0;
        float searchRad = texelSize * 8.0 / max(distortFactor, 0.35);
        for (int b = 0; b < 4; b++) {
            vec2 off = rot * POISSON_24[b * 5] * searchRad;
            float d = texture(shadowTex1, shadowUV.xy + off).r;
            if (d < refDepth) {
                avgBlocker += d;
                blockerCount += 1.0;
            }
        }
        if (blockerCount > 0.0) {
            avgBlocker /= blockerCount;
            float penumbra = clamp((refDepth - avgBlocker) * 48.0, 0.55, 3.4);
            filterRadius = texelSize * penumbra * 2.4 * SHADOW_SOFTNESS / max(distortFactor, 0.45);
        }
    #endif

    vec3 shadowSum = vec3(0.0);
    for (int i = 0; i < SHADOW_SAMPLES; i++) {
        vec2 off = rot * POISSON_24[i] * filterRadius;
        vec2 uv = shadowUV.xy + off;

        float opaqueDepth = texture(shadowTex1, uv).r;
        float allDepth    = texture(shadowTex0, uv).r;

        float opaqueVis = step(refDepth, opaqueDepth);
        float allVis    = step(refDepth, allDepth);

        if (opaqueVis > 0.5 && allVis < 0.5) {
            // Light passed through translucent geometry (stained glass or water)!
            vec4 sCol = texture(shadowColor0, uv);
            // Water encodes alpha < 0.25 in shadowcolor0; stained glass carries rich tint!
            vec3 tint = mix(vec3(0.75, 0.90, 0.96), toLinear(sCol.rgb) * 1.35, saturate(sCol.a * 1.4));
            shadowSum += tint;
        } else {
            shadowSum += vec3(opaqueVis);
        }
    }

    vec3 result = shadowSum / float(SHADOW_SAMPLES);
    return mix(vec3(1.0), result, edgeFade);
}

#endif
