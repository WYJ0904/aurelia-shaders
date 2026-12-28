#ifndef AURELIA_NETHER_GLSL
#define AURELIA_NETHER_GLSL

#include "/lib/common.glsl"

// =============================================================================
// Aurelia Shaders - Dedicated Nether Atmosphere, Biomes, Heat & Molten Glow
// =============================================================================

struct NetherBiomePalette {
    vec3 fogBase;
    vec3 ceilingAmbient;
    vec3 floorLavaBounce;
    vec3 scatterTint;
    float fogDensityMul;
    float heatIntensity;
};

// Automatically adapt to all 5 Nether biomes using Minecraft's smooth fogColor!
// (Nether Wastes, Crimson Forest, Warped Forest, Soul Sand Valley, Basalt Deltas)
NetherBiomePalette getNetherPalette(vec3 vanillaFogSRGB) {
    vec3 vf = toLinear(vanillaFogSRGB);
    float r = vf.r, g = vf.g, b = vf.b;

    // Smooth biome weights derived from vanilla biome fog chromaticity (zero hard pops!)
    float isWarped  = smoothstep(0.015, 0.08, b - r * 0.85) * smoothstep(0.01, 0.06, g + b - r);
    float isSoul    = smoothstep(0.012, 0.065, (g + b) * 0.5 - r * 0.9) * (1.0 - isWarped * 0.5);
    float isBasalt  = smoothstep(0.03, 0.14, min(r, min(g, b)) / max(max(r, max(g, b)), 1e-4) - 0.35) * smoothstep(0.04, 0.16, r + g + b);
    float isCrimson = smoothstep(0.02, 0.12, r - g * 2.2) * (1.0 - isWarped) * (1.0 - isBasalt);

    // Base: Nether Wastes (deep volcanic charcoal-obsidian + glowing ember heat, NOT flat red or milky beige!)
    NetherBiomePalette p;
    p.fogBase         = vec3(0.075, 0.020, 0.010);
    p.ceilingAmbient  = vec3(0.024, 0.011, 0.014);
    p.floorLavaBounce = vec3(0.320, 0.082, 0.012);
    p.scatterTint     = vec3(0.920, 0.280, 0.055);
    p.fogDensityMul   = 0.88;
    p.heatIntensity   = 1.0;

    // Crimson Forest: deep crimson spore haze & dark warm shadow contrast
    p.fogBase         = mix(p.fogBase,         vec3(0.105, 0.016, 0.022), isCrimson * 0.85);
    p.ceilingAmbient  = mix(p.ceilingAmbient,  vec3(0.036, 0.012, 0.018), isCrimson * 0.85);
    p.scatterTint     = mix(p.scatterTint,     vec3(0.960, 0.200, 0.100), isCrimson * 0.80);

    // Warped Forest: moody bioluminescent teal-indigo contrasting against hot lava below
    p.fogBase         = mix(p.fogBase,         vec3(0.014, 0.058, 0.076), isWarped * 0.90);
    p.ceilingAmbient  = mix(p.ceilingAmbient,  vec3(0.014, 0.048, 0.068), isWarped * 0.88);
    p.floorLavaBounce = mix(p.floorLavaBounce, vec3(0.180, 0.095, 0.045), isWarped * 0.55);
    p.scatterTint     = mix(p.scatterTint,     vec3(0.160, 0.620, 0.680), isWarped * 0.85);
    p.heatIntensity   = mix(p.heatIntensity,   0.65,                      isWarped);

    // Soul Sand Valley: eerie spectral blue-slate mist
    p.fogBase         = mix(p.fogBase,         vec3(0.016, 0.044, 0.072), isSoul * 0.88);
    p.ceilingAmbient  = mix(p.ceilingAmbient,  vec3(0.016, 0.036, 0.064), isSoul * 0.88);
    p.scatterTint     = mix(p.scatterTint,     vec3(0.220, 0.540, 0.780), isSoul * 0.82);
    p.fogDensityMul   = mix(p.fogDensityMul,   1.05,                      isSoul);

    // Basalt Deltas: volcanic charcoal ash + glowing molten underbelly
    p.fogBase         = mix(p.fogBase,         vec3(0.042, 0.038, 0.046), isBasalt * 0.88);
    p.ceilingAmbient  = mix(p.ceilingAmbient,  vec3(0.030, 0.028, 0.036), isBasalt * 0.88);
    p.floorLavaBounce = mix(p.floorLavaBounce, vec3(0.300, 0.075, 0.016), isBasalt * 0.85);
    p.scatterTint     = mix(p.scatterTint,     vec3(0.620, 0.300, 0.160), isBasalt * 0.75);
    p.fogDensityMul   = mix(p.fogDensityMul,   1.15,                      isBasalt);
    p.heatIntensity   = mix(p.heatIntensity,   1.25,                      isBasalt);

    return p;
}

// Nether environment radiance for reflections & background sky
vec3 evalNetherSky(vec3 dirWorld, vec3 vanillaFogSRGB, float timeSec) {
    NetherBiomePalette p = getNetherPalette(vanillaFogSRGB);
    float up = dirWorld.y * 0.5 + 0.5;
    float lavaGlow = exp(-max(dirWorld.y + 0.15, 0.0) * 4.5);
    float wisps = fbm3D(dirWorld * 4.5 + vec3(0.0, -timeSec * 0.12, 0.0), 3);

    vec3 col = mix(p.floorLavaBounce * 0.85, p.ceilingAmbient * 1.15, smoothstep(0.15, 0.85, up));
    col += p.fogBase * (0.65 + 0.55 * wisps);
    col += vec3(0.95, 0.28, 0.04) * lavaGlow * 0.42 * p.heatIntensity;
    return col;
}

// Physically inspired Nether directional fill + lava underlighting
vec3 evalNetherDirectAndAmbient(
    vec3 worldPos,
    vec3 N,
    vec3 V,
    vec3 albedo,
    float roughness,
    float metallic,
    float f0Scalar,
    float ao,
    vec3 vanillaFogSRGB
) {
    NetherBiomePalette p = getNetherPalette(vanillaFogSRGB);

    // Height-aware lava ocean underglow (stronger near lava level y ~ 31, gently fades high up)
    float lavaProximity = exp(-abs(worldPos.y - 31.0) / 48.0);
    float nadirFactor = saturate(-N.y * 0.5 + 0.5);
    float zenithFactor = saturate(N.y * 0.5 + 0.5);

    // Asymmetric cavern ambient gives dramatic 3D sculptural relief to Nether architecture!
    vec3 ambDown = p.floorLavaBounce * (0.45 + 0.95 * lavaProximity);
    vec3 ambUp   = p.ceilingAmbient * 1.35 + vec3(0.035, 0.025, 0.028);
    vec3 ambSide = p.fogBase * 0.85;

    vec3 hemiAmb = mix(ambDown, ambUp, zenithFactor) + ambSide * (1.0 - abs(N.y)) * 0.55;

    // Subtle directional fiery key from below/horizon so metals & basalt catch molten glints!
    vec3 magmaKeyDir = normalize(vec3(0.35, -0.45, 0.40));
    vec3 magmaSpec = evalDirectPBR(N, V, magmaKeyDir, albedo, roughness, metallic, f0Scalar)
                   * p.scatterTint * (0.35 + 0.55 * lavaProximity);

    // Subtle cool/biome top rim to preserve silhouette & stone legibility
    vec3 rimDir = normalize(vec3(-0.45, 0.82, -0.35));
    vec3 topRim = evalDirectPBR(N, V, rimDir, albedo, roughness, metallic, f0Scalar)
                * (p.ceilingAmbient * 2.2 + vec3(0.06, 0.04, 0.05));

    vec3 diffuse = albedo * INV_PI * (1.0 - metallic) * hemiAmb * 2.6;
    return (diffuse + magmaSpec + topRim) * mix(0.28, 1.0, ao);
}

// High-temperature air distortion UV offset for Nether heat shimmer
vec2 computeNetherHeatWarp(vec2 uv, float linearDepth, vec3 worldPos, float timeSec, float heatIntensity) {
    #if NETHER_HEAT_DISTORTION == 0
        return vec2(0.0);
    #endif
    // Stronger at medium-far distance & near lava altitude, zero close-up so text/blocks stay sharp!
    float distFactor = smoothstep(10.0, 65.0, linearDepth) * (1.0 - smoothstep(140.0, 260.0, linearDepth) * 0.4);
    float altFactor  = mix(0.55, 1.35, exp(-max(worldPos.y - 31.0, 0.0) / 42.0));

    vec2 p1 = uv * vec2(18.0, 12.0) - vec2(0.0, timeSec * 1.85);
    vec2 p2 = uv * vec2(31.0, 22.0) - vec2(timeSec * 0.4, timeSec * 2.75);

    float nx = (valueNoise2D(p1) - 0.5) + (valueNoise2D(p2) - 0.5) * 0.5;
    float ny = (valueNoise2D(p1 + 17.3) - 0.5) + (valueNoise2D(p2 + 31.7) - 0.5) * 0.5;

    float amp = 0.0022 * NETHER_HEAT_DISTORTION * heatIntensity * distFactor * altFactor;
    return vec2(nx, ny * 0.7) * amp;
}

#endif
