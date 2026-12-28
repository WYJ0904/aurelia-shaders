#ifndef AURELIA_WATER_GLSL
#define AURELIA_WATER_GLSL

#include "/lib/common.glsl"

// =============================================================================
// Aurelia Shaders - Dynamic Water Waves, Rain Ripples, Absorption & Caustics
// =============================================================================

// Multi-directional Gerstner-inspired + FBM capillary water height field
float evalWaterWaveHeight(vec2 xz, float timeSec, float rainStrength) {
    #if WATER_WAVES_ENABLED == 0
        return 0.0;
    #endif
    float h = 0.0;

    // Swell waves (long ocean/lake rhythm)
    vec2 d1 = normalize(vec2( 0.85,  0.52));
    vec2 d2 = normalize(vec2(-0.62,  0.78));
    vec2 d3 = normalize(vec2( 0.34, -0.94));
    vec2 d4 = normalize(vec2(-0.91, -0.41));

    float p1 = dot(xz, d1) * 0.72 + timeSec * 1.45;
    float p2 = dot(xz, d2) * 1.18 + timeSec * 1.95;
    float p3 = dot(xz, d3) * 2.05 + timeSec * 2.60;
    float p4 = dot(xz, d4) * 3.40 + timeSec * 3.20;

    // Trochoidal sharpened crests (1 - |sin|) blended with smooth sinusoids
    h += sin(p1) * 0.048;
    h += sin(p2 + cos(p1) * 0.4) * 0.030;
    h += sin(p3) * 0.016;
    h += sin(p4) * 0.008;

    // Fine capillary ripples via animated FBM
    vec2 flowA = xz * 1.35 + vec2(timeSec * 0.48, timeSec * 0.32);
    vec2 flowB = xz * 2.40 + vec2(-timeSec * 0.38, timeSec * 0.55);
    h += (valueNoise2D(flowA) - 0.5) * 0.018;
    h += (valueNoise2D(flowB) - 0.5) * 0.010;

    // Stormy weather amplifies swells gently
    h *= mix(1.0, 1.45, rainStrength);
    return h;
}

// Expanding concentric raindrop ripples (used on BOTH water AND rain puddles!)
float evalRainRipples(vec2 xz, float timeSec, float rainStrength) {
    if (rainStrength <= 0.01) return 0.0;

    float ripple = 0.0;
    // Two staggered tile grids for natural non-repeating rain impacts
    for (int layer = 0; layer < 2; layer++) {
        float scale = (layer == 0) ? 1.65 : 2.35;
        vec2 p = xz * scale + vec2(float(layer) * 13.7, float(layer) * 29.3);
        vec2 cell = floor(p);
        vec2 f = fract(p);

        for (int dy = -1; dy <= 1; dy++) {
            for (int dx = -1; dx <= 1; dx++) {
                vec2 g = vec2(float(dx), float(dy));
                vec2 rnd = hash22(cell + g);
                float period = 0.85 + rnd.x * 0.55;
                float age = fract(timeSec / period + rnd.y);
                vec2 center = g + 0.18 + rnd * 0.64;
                float dist = length(f - center);

                float ringRadius = age * 0.62;
                float ring = exp(-sqr((dist - ringRadius) * 18.0)) * sin((dist - ringRadius) * 34.0);
                float fade = (1.0 - age) * (1.0 - age) * smoothstep(0.0, 0.08, age);
                ripple += ring * fade;
            }
        }
    }
    return ripple * 0.018 * rainStrength;
}

// Analytical/finite-difference world-space water normal
vec3 computeWaterNormalWorld(vec3 worldPos, vec3 geoNormalWorld, float timeSec, float rainStrength, float skyLight) {
    float eps = 0.06;
    float rainMask = rainStrength * smoothstep(0.55, 0.92, skyLight);

    float hC = evalWaterWaveHeight(worldPos.xz, timeSec, rainStrength) + evalRainRipples(worldPos.xz, timeSec, rainMask);
    float hX = evalWaterWaveHeight(worldPos.xz + vec2(eps, 0.0), timeSec, rainStrength) + evalRainRipples(worldPos.xz + vec2(eps, 0.0), timeSec, rainMask);
    float hZ = evalWaterWaveHeight(worldPos.xz + vec2(0.0, eps), timeSec, rainStrength) + evalRainRipples(worldPos.xz + vec2(0.0, eps), timeSec, rainMask);

    vec3 waveN = normalize(vec3((hC - hX) / eps, 1.0, (hC - hZ) / eps));

    // Blend smoothly with geometric normal so waterfalls/flowing sides stay natural
    float topMask = smoothstep(0.4, 0.85, geoNormalWorld.y);
    if (topMask < 0.99) {
        // Side-flowing waterfall ripples along Y
        float flowH1 = valueNoise2D(vec2(worldPos.x + worldPos.z, worldPos.y * 1.5 + timeSec * 4.5));
        float flowH2 = valueNoise2D(vec2(worldPos.x + worldPos.z + 0.1, worldPos.y * 1.5 + timeSec * 4.5 + 0.1));
        vec3 sideN = normalize(geoNormalWorld + vec3(flowH1 - 0.5, (flowH1 - flowH2), flowH2 - 0.5) * 0.18);
        return normalize(mix(sideN, waveN, topMask));
    }
    return waveN;
}

// Crisp animated dual-layer refracted Voronoi/wave underwater caustics!
float computeWaterCaustics(vec3 worldPos, vec3 sunDir, float timeSec) {
    #if CAUSTICS_ENABLED == 0
        return 0.0;
    #endif
    // Project along sun ray onto water surface plane so caustics align with sunlight angle!
    vec2 projXZ = worldPos.xz - sunDir.xz * (worldPos.y / max(sunDir.y, 0.25));

    vec2 p1 = projXZ * 0.52 + vec2(timeSec * 0.34, timeSec * 0.22);
    vec2 p2 = projXZ * 0.68 - vec2(timeSec * 0.26, -timeSec * 0.31);

    // Subtle organic wave warp
    vec2 warp = vec2(valueNoise2D(p1 * 0.7), valueNoise2D(p2 * 0.7)) * 0.45;
    float v1 = voronoi2D(p1 + warp);
    float v2 = voronoi2D(p2 - warp * 0.8);

    // Bright cellular web ridges
    float c1 = pow(saturate(v1 * 1.25), 3.2);
    float c2 = pow(saturate(v2 * 1.25), 3.2);
    float caustic = pow(saturate((c1 + c2) * 0.78), 1.6) * 2.2;
    return clamp(caustic, 0.0, 2.4);
}

// Physically inspired Beer-Lambert spectral absorption in water
// Shallow water = crystal clear turquoise; deep ocean = rich deep sapphire (never black/muddy!)
vec3 computeWaterTransmittance(float waterDepth) {
    vec3 sigmaA = vec3(0.34, 0.115, 0.068) / max(WATER_CLARITY, 0.25);
    return exp(-max(waterDepth, 0.0) * sigmaA);
}

// Water scattering in-scatter color (luminous turquoise-blue when lit by sun/sky)
vec3 computeWaterScatterColor(vec3 skyAmbient, vec3 sunColor, float dayFactor, float skyLight) {
    vec3 baseWater = vec3(0.025, 0.16, 0.22);
    vec3 lit = baseWater * (skyAmbient * 1.15 + sunColor * 0.20 + vec3(0.02, 0.05, 0.08));
    return lit * mix(0.25, 1.0, skyLight);
}

// Water Fresnel (IOR 1.333 -> F0 = 0.02)
float waterFresnel(float NoV) {
    float f0 = 0.02;
    return f0 + (1.0 - f0) * pow(saturate(1.0 - NoV), 5.0);
}

#endif
