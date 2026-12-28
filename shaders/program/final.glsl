// =============================================================================
// Aurelia Shaders - Final Pass:
//   Adaptive Auto-Exposure, Soft HDR Bloom, AgX / ACES Filmic Tone Mapping,
//   Post-Tonemap Contrast-Adaptive Sharpening / FXAA, Vibrance, Vignette & Dither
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

uniform sampler2D colortex0;    // TAA-resolved HDR (.rgb) + adaptedLum (.a)
uniform sampler2D colortex6;    // Multi-scale Soft HDR Bloom
uniform float viewWidth;
uniform float viewHeight;

in vec2 vTexCoord;

layout(location = 0) out vec4 outFinal;

vec3 mapPixel(vec3 hdr, vec3 bloom, float exposure) {
    hdr = max(hdr, vec3(0.0));
    #if BLOOM_ENABLED == 1
        hdr += max(bloom, vec3(0.0)) * (0.13 * BLOOM_STRENGTH);
    #endif
    return applyTonemap(hdr * exposure);
}

void main() {
    vec2 invRes = 1.0 / vec2(viewWidth, viewHeight);
    vec4 centerData = texture(colortex0, vTexCoord);
    float adaptedLum = max(centerData.a, 0.02);

    // Smooth Natural Auto-Exposure (calibrated for true linear RGBA16F + single-gamma AgX!)
    float exposure = 1.25;
    #if AUTO_EXPOSURE_ENABLED == 1
        #ifdef DIMENSION_NETHER
            float autoExp = 0.44 / pow(adaptedLum, 0.44);
            exposure = clamp(autoExp, 0.72, 1.85);
        #elif defined(DIMENSION_END)
            float autoExp = 0.40 / pow(adaptedLum, 0.42);
            exposure = clamp(autoExp, 0.68, 1.65);
        #else
            float autoExp = 0.46 / pow(adaptedLum, 0.45);
            exposure = clamp(autoExp, 0.78, 1.75);
        #endif
    #endif
    exposure *= exp2(EXPOSURE_BIAS);

    vec3 bloomC = texture(colortex6, vTexCoord).rgb;
    vec3 mapped;

    #if TAA_ENABLED == 1
        // Tone-map center + 4 neighbors FIRST, then apply artifact-free bounded CAS in [0,1] display space!
        // This completely prevents dark ringing outlines around grass/foliage against bright skies!
        vec3 c = mapPixel(centerData.rgb, bloomC, exposure);
        vec3 n = mapPixel(texture(colortex0, vTexCoord + vec2(0.0,  invRes.y)).rgb, bloomC, exposure);
        vec3 s = mapPixel(texture(colortex0, vTexCoord + vec2(0.0, -invRes.y)).rgb, bloomC, exposure);
        vec3 e = mapPixel(texture(colortex0, vTexCoord + vec2( invRes.x, 0.0)).rgb, bloomC, exposure);
        vec3 w = mapPixel(texture(colortex0, vTexCoord + vec2(-invRes.x, 0.0)).rgb, bloomC, exposure);

        vec3 minN = min(c, min(min(n, s), min(e, w)));
        vec3 maxN = max(c, max(max(n, s), max(e, w)));
        vec3 contrast = maxN - minN;
        // Reduce sharpening on extreme silhouette edges (e.g. grass against sky) for silky smooth edges!
        float edgeMask = 1.0 - smoothstep(0.18, 0.45, luminance(contrast));
        vec3 avg = (n + s + e + w) * 0.25;
        mapped = clamp(c + (c - avg) * (0.28 * edgeMask), minN, maxN);
    #else
        vec3 hdrAA = applyFXAA(colortex0, vTexCoord, invRes);
        mapped = mapPixel(hdrAA, bloomC, exposure);
    #endif

    // Subtle filmic vibrance & saturation control
    float luma = luminance(mapped);
    mapped = mix(vec3(luma), mapped, SATURATION_BOOST);
    mapped = saturate(mapped);

    // Subtle shadow contrast S-curve for cinema depth
    mapped = mix(mapped, mapped * mapped * (3.0 - 2.0 * mapped), 0.14);

    // Very gentle cinematic lens vignette
    vec2 vPos = vTexCoord * 2.0 - 1.0;
    float vig = 1.0 - dot(vPos, vPos) * 0.07;
    mapped *= clamp(vig, 0.88, 1.0);

    // Encode to sRGB + 8-bit IGN dithering (zero sky gradient banding!)
    vec3 srgb = toSRGB(mapped);
    float dither = (interleavedGradientNoise(gl_FragCoord.xy) - 0.5) / 255.0;
    srgb = saturate(srgb + vec3(dither));

    outFinal = vec4(srgb, 1.0);
}

#endif
