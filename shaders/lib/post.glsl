#ifndef AURELIA_POST_GLSL
#define AURELIA_POST_GLSL

#include "/lib/common.glsl"

// =============================================================================
// Aurelia Shaders - Filmic Tone Mapping (AgX & ACES), YCoCg TAA & FXAA
// =============================================================================

// --- AgX Filmic Tone Mapping (Troy Sobotka AgX -> linear display output [0, 1]) ---
vec3 agxDefaultContrastApprox(vec3 x) {
    vec3 x2 = x * x;
    vec3 x4 = x2 * x2;
    return saturate(
           + 15.5     * x4 * x2
           - 40.14    * x4 * x
           + 31.96    * x4
           - 6.868    * x2 * x
           + 0.4298   * x2
           + 0.1191   * x
           - 0.00232
    );
}

vec3 tonemapAgX(vec3 color) {
    // Column-major AgX inset & outset matrices (OpenGL/Vulkan GLSL standard)
    const mat3 agxMat = mat3(
        0.842479062253094,  0.0423282422610123, 0.0423756549057051,
        0.0784335999999992, 0.878468636469772,  0.0784336,
        0.0792237451477643, 0.0791661274605434, 0.879142973793104
    );
    const mat3 agxMatInv = mat3(
         1.19687900512017,   -0.0528968517574562, -0.0529716355144438,
        -0.0980208811401368,  1.15190312990417,   -0.0980434501171241,
        -0.0990297440797205, -0.0989611768448433,  1.15107367264116
    );

    const float minEv = -12.47393;
    const float maxEv = 4.026069;

    vec3 val = agxMat * max(color, vec3(1e-6));
    val = clamp(log2(max(val, vec3(1e-6))), minEv, maxEv);
    val = (val - minEv) / (maxEv - minEv);
    val = agxDefaultContrastApprox(val);
    val = max(agxMatInv * val, vec3(0.0));

    // AgX polynomial outputs display-encoded (~gamma 2.2) values; convert cleanly to linear [0,1]
    // so final.glsl applies sRGB encoding ONCE (zero double-gamma washout!)
    val = pow(saturate(val), vec3(2.2));

    // Punchy cinematic color richness
    vec3 luma = vec3(luminance(val));
    val = mix(luma, val, 1.16);
    return saturate(val);
}

// --- ACES Fitted Filmic Tone Mapping ---
vec3 tonemapACES(vec3 x) {
    const float a = 2.51;
    const float b = 0.03;
    const float c = 2.43;
    const float d = 0.59;
    const float e = 0.14;
    return saturate((x * (a * x + b)) / (x * (c * x + d) + e));
}

vec3 applyTonemap(vec3 hdr) {
    #if TONEMAP_OPERATOR == 0
        return tonemapAgX(hdr);
    #else
        return tonemapACES(hdr);
    #endif
}

// --- YCoCg Color Space for Ghost-Free TAA Variance Clamping ---
vec3 rgbToYCoCg(vec3 c) {
    return vec3(
         0.25 * c.r + 0.50 * c.g + 0.25 * c.b,
         0.50 * c.r              - 0.50 * c.b,
        -0.25 * c.r + 0.50 * c.g - 0.25 * c.b
    );
}

vec3 ycocgToRgb(vec3 c) {
    return vec3(
        c.x + c.y - c.z,
        c.x       + c.z,
        c.x - c.y - c.z
    );
}

vec3 clipToAABB(vec3 history, vec3 minVal, vec3 maxVal) {
    vec3 center = 0.5 * (maxVal + minVal);
    vec3 extents = 0.5 * (maxVal - minVal) + vec3(1e-4);
    vec3 offset = history - center;
    vec3 ts = abs(offset / extents);
    float maxT = max(ts.x, max(ts.y, ts.z));
    if (maxT > 1.0) {
        return center + offset / maxT;
    }
    return history;
}

// --- Fast Edge-Aware FXAA (used when TAA_ENABLED == 0) ---
vec3 applyFXAA(sampler2D tex, vec2 uv, vec2 invRes) {
    vec3 rgbM  = texture(tex, uv).rgb;
    vec3 rgbNW = texture(tex, uv + vec2(-1.0, -1.0) * invRes).rgb;
    vec3 rgbNE = texture(tex, uv + vec2( 1.0, -1.0) * invRes).rgb;
    vec3 rgbSW = texture(tex, uv + vec2(-1.0,  1.0) * invRes).rgb;
    vec3 rgbSE = texture(tex, uv + vec2( 1.0,  1.0) * invRes).rgb;

    float lumaM  = luminance(rgbM);
    float lumaNW = luminance(rgbNW);
    float lumaNE = luminance(rgbNE);
    float lumaSW = luminance(rgbSW);
    float lumaSE = luminance(rgbSE);

    float lumaMin = min(lumaM, min(min(lumaNW, lumaNE), min(lumaSW, lumaSE)));
    float lumaMax = max(lumaM, max(max(lumaNW, lumaNE), max(lumaSW, lumaSE)));
    float lumaRange = lumaMax - lumaMin;

    if (lumaRange < max(0.0312, lumaMax * 0.125)) {
        return rgbM;
    }

    vec2 dir;
    dir.x = -((lumaNW + lumaNE) - (lumaSW + lumaSE));
    dir.y =  ((lumaNW + lumaSW) - (lumaNE + lumaSE));

    float dirReduce = max((lumaNW + lumaNE + lumaSW + lumaSE) * 0.03125, 1.0 / 128.0);
    float rcpDirMin = 1.0 / (min(abs(dir.x), abs(dir.y)) + dirReduce);
    dir = clamp(dir * rcpDirMin, vec2(-6.0), vec2(6.0)) * invRes;

    vec3 rgbA = 0.5 * (
        texture(tex, uv + dir * (1.0 / 3.0 - 0.5)).rgb +
        texture(tex, uv + dir * (2.0 / 3.0 - 0.5)).rgb
    );
    vec3 rgbB = rgbA * 0.5 + 0.25 * (
        texture(tex, uv + dir * -0.5).rgb +
        texture(tex, uv + dir *  0.5).rgb
    );

    float lumaB = luminance(rgbB);
    return (lumaB < lumaMin || lumaB > lumaMax) ? rgbA : rgbB;
}

#endif
