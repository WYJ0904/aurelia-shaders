// =============================================================================
// Aurelia Shaders - Composite Pass 2: Multi-Scale Soft Bloom Vertical & Halo Blur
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

uniform sampler2D colortex5;
uniform float viewWidth;
uniform float viewHeight;

in vec2 vTexCoord;

/* RENDERTARGETS: 6 */
layout(location = 0) out vec4 outBloomFinal;

void main() {
    #if BLOOM_ENABLED == 0
        outBloomFinal = vec4(0.0);
        return;
    #endif

    vec2 invRes = 1.0 / vec2(viewWidth, viewHeight);

    // Vertical Gaussian pass (matches H-blur) + wide soft halo scatter taps!
    const float offsets[6] = float[6](0.0, 1.45, 3.35, 5.85, 9.20, 13.5);
    const float weights[6] = float[6](0.20, 0.175, 0.125, 0.068, 0.025, 0.007);

    vec3 tight = texture(colortex5, vTexCoord).rgb * weights[0];
    for (int i = 1; i < 6; i++) {
        vec2 off = vec2(0.0, offsets[i] * invRes.y * 2.2);
        tight += texture(colortex5, clamp(vTexCoord + off, vec2(0.001), vec2(0.999))).rgb * weights[i];
        tight += texture(colortex5, clamp(vTexCoord - off, vec2(0.001), vec2(0.999))).rgb * weights[i];
    }

    // Wide cinematic atmospheric glow halo (8 radial taps at broad radius)
    vec3 wide = vec3(0.0);
    float rad = 24.0;
    for (int i = 0; i < 8; i++) {
        float a = float(i) * (TAU / 8.0) + 0.39;
        vec2 off = vec2(cos(a), sin(a)) * invRes * rad;
        wide += texture(colortex5, clamp(vTexCoord + off, vec2(0.001), vec2(0.999))).rgb;
    }
    wide *= (1.0 / 8.0);

    vec3 bloom = tight * 0.68 + wide * 0.32;
    outBloomFinal = vec4(max(bloom, vec3(0.0)), 1.0);
}

#endif
