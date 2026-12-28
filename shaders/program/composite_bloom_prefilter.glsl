// =============================================================================
// Aurelia Shaders - Composite Pass 1: HDR Soft-Knee Bloom Prefilter & H-Blur
// =============================================================================

#include "/lib/common.glsl"

#ifdef VERTEX_SHADER

out vec2 vTexCoord;

void main() {
    vTexCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    gl_Position = ftransform();
}

#endif

#ifdef FRAGMENT_SHADER

uniform sampler2D colortex0;
uniform float viewWidth;
uniform float viewHeight;

in vec2 vTexCoord;

/* RENDERTARGETS: 5 */
layout(location = 0) out vec4 outBloomH;

vec3 extractBright(vec3 hdr) {
    // Sanitize NaN/Inf and suppress extreme single-pixel specular fireflies
    hdr = max(hdr, vec3(0.0));
    float l = luminance(hdr);
    if (isnan(l) || isinf(l)) return vec3(0.0);

    // Soft-knee threshold around 1.15 HDR so emissives, lava, torches & sun bloom naturally
    const float threshold = 1.15;
    const float knee = 0.65;
    float soft = l - threshold + knee;
    soft = clamp(soft, 0.0, 2.0 * knee);
    soft = (soft * soft) / (4.0 * knee + 1e-5);
    float contrib = max(soft, l - threshold) / max(l, 1e-5);

    vec3 bright = hdr * saturate(contrib);
    // Gentle firefly cap
    float bLum = luminance(bright);
    if (bLum > 12.0) {
        bright *= 12.0 / bLum;
    }
    return bright;
}

void main() {
    #if BLOOM_ENABLED == 0
        outBloomH = vec4(0.0);
        return;
    #endif

    vec2 invRes = 1.0 / vec2(viewWidth, viewHeight);

    // Wide 11-tap separable horizontal Gaussian blur (radius scales cleanly with resolution!)
    const float offsets[6] = float[6](0.0, 1.45, 3.35, 5.85, 9.20, 13.5);
    const float weights[6] = float[6](0.20, 0.175, 0.125, 0.068, 0.025, 0.007);

    vec3 sum = extractBright(texture(colortex0, vTexCoord).rgb) * weights[0];
    for (int i = 1; i < 6; i++) {
        vec2 off = vec2(offsets[i] * invRes.x * 2.2, 0.0);
        sum += extractBright(texture(colortex0, clamp(vTexCoord + off, vec2(0.001), vec2(0.999))).rgb) * weights[i];
        sum += extractBright(texture(colortex0, clamp(vTexCoord - off, vec2(0.001), vec2(0.999))).rgb) * weights[i];
    }

    outBloomH = vec4(sum, 1.0);
}

#endif
