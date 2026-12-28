#ifndef AURELIA_CLOUDS_GLSL
#define AURELIA_CLOUDS_GLSL

#include "/lib/atmosphere.glsl"

// =============================================================================
// Aurelia Shaders - Volumetric 3D Dynamic Clouds & Cloud Shadows
// =============================================================================

const float CLOUD_BASE_Y = 185.0;
const float CLOUD_TOP_Y  = 255.0;
const float CLOUD_THICK  = CLOUD_TOP_Y - CLOUD_BASE_Y;

// Sample sculpted 3D cumulus cloud density at world-space position
float sampleCloudDensity(vec3 worldPos, float timeSec, float rainStrength, bool highDetail) {
    float h = (worldPos.y - CLOUD_BASE_Y) / CLOUD_THICK;
    if (h <= 0.0 || h >= 1.0) return 0.0;

    // Cumulus vertical height profile: crisp flat base, billowing domed towers!
    float heightProfile = smoothstep(0.0, 0.14, h) * smoothstep(1.0, 0.48, h);

    vec2 wind = vec2(timeSec * 3.8, timeSec * 1.4);
    vec2 p2 = (worldPos.xz + wind) * 0.0029;

    // Macro cumulus field with sharper silhouette edges
    float macro = fbm2D(p2, 4);
    float coverage = mix(CLOUD_COVERAGE, 0.86, rainStrength);
    float base = smoothstep(1.0 - coverage * 0.95, 1.0 - coverage * 0.32, macro);

    if (base <= 0.001) return 0.0;

    float density = base * heightProfile;
    if (highDetail) {
        // Multi-frequency billowing cumulus tufts & wisp erosion!
        vec3 p3 = (worldPos + vec3(wind.x, 0.0, wind.y)) * 0.014;
        float billow = fbm3D(p3, 3);
        float fine   = valueNoise3D(p3 * 2.6 + vec3(7.1, 13.3, 5.7));
        float erode  = (1.0 - billow) * 0.48 + (1.0 - fine) * 0.18;
        density = saturate(density - erode * (1.0 - base * 0.42));
        density = smoothstep(0.04, 0.65, density);
    }

    return density * mix(0.072, 0.105, rainStrength);
}

// Fast 2D cloud shadow projection onto terrain & water!
float getCloudShadow(vec3 worldPos, vec3 sunDir, float timeSec, float rainStrength) {
    #if CLOUD_QUALITY == 0
        return 1.0;
    #endif
    if (sunDir.y <= 0.03) return 1.0;

    float t = (CLOUD_BASE_Y + CLOUD_THICK * 0.35 - worldPos.y) / max(sunDir.y, 0.08);
    if (t < 0.0) return 1.0;
    vec3 hitPos = worldPos + sunDir * min(t, 1200.0);

    vec2 wind = vec2(timeSec * 3.8, timeSec * 1.4);
    float macro = fbm2D((hitPos.xz + wind) * 0.0024, 3);
    float coverage = mix(CLOUD_COVERAGE, 0.84, rainStrength);
    float c = linearStep(1.0 - coverage, 1.0 - coverage * 0.25, macro);
    // Soft subtle cloud shadows across landscape (never harsh pitch black!)
    return mix(1.0, 0.52, c * smoothstep(0.03, 0.18, sunDir.y) * (1.0 - rainStrength * 0.6));
}

// Raymarch volumetric clouds into sky radiance
// Returns vec4(inScatteredLight.rgb, transmittance)
vec4 renderVolumetricClouds(
    vec3 rayOriginWorld,
    vec3 rayDirWorld,
    vec3 sunDir,
    vec3 moonDir,
    float rainStrength,
    float timeSec,
    float dither
) {
    if (rayDirWorld.y <= 0.008) return vec4(0.0, 0.0, 0.0, 1.0);

    // Intersect slab [CLOUD_BASE_Y, CLOUD_TOP_Y]
    float t0 = (CLOUD_BASE_Y - rayOriginWorld.y) / rayDirWorld.y;
    float t1 = (CLOUD_TOP_Y  - rayOriginWorld.y) / rayDirWorld.y;
    float tStart = max(min(t0, t1), 0.0);
    float tEnd   = max(t0, t1);
    if (tEnd <= 0.0 || tStart > 4500.0) return vec4(0.0, 0.0, 0.0, 1.0);
    tEnd = min(tEnd, 4500.0);

    #if CLOUD_QUALITY == 0
        const int STEPS = 10;
        const bool DETAIL = false;
    #elif CLOUD_QUALITY == 1
        const int STEPS = 18;
        const bool DETAIL = true;
    #elif CLOUD_QUALITY == 2
        const int STEPS = 28;
        const bool DETAIL = true;
    #else
        const int STEPS = 40;
        const bool DETAIL = true;
    #endif

    float stepLen = (tEnd - tStart) / float(STEPS);
    vec3 lightDir = (sunDir.y > -0.02) ? sunDir : moonDir;
    float cosTheta = dot(rayDirWorld, lightDir);

    // Dual-lobe Henyey-Greenstein phase (bright silver lining + warm forward scatter)
    float phase = mix(hgPhase(cosTheta, 0.72), hgPhase(cosTheta, -0.22), 0.30) * 3.8 + 0.25;

    float dayFactor, sunsetFactor, nightFactor;
    getTimeFactors(sunDir, dayFactor, sunsetFactor, nightFactor);

    vec3 sunLight = getSunColor(sunDir, rainStrength) * 0.48 + getMoonColor(moonDir, rainStrength) * 0.85;
    vec3 skyAmb, groundAmb;
    getOverworldAmbient(sunDir, moonDir, rainStrength, skyAmb, groundAmb);

    vec3 accumLight = vec3(0.0);
    float transmittance = 1.0;

    for (int i = 0; i < STEPS; i++) {
        float t = tStart + (float(i) + dither) * stepLen;
        vec3 p = rayOriginWorld + rayDirWorld * t;

        float dens = sampleCloudDensity(p, timeSec, rainStrength, DETAIL);
        if (dens > 0.0004) {
            // 2-tap sun optical depth march for realistic self-shadowing & warm sunset undersides
            float sunDens = sampleCloudDensity(p + lightDir * 16.0, timeSec, rainStrength, false)
                          + sampleCloudDensity(p + lightDir * 42.0, timeSec, rainStrength, false) * 1.4;
            float sunOptDepth = sunDens * 24.0;

            // Multi-scattering Beer-Powder energy conservation with crisp sunlit tops & cool shadowed bases!
            float beer = exp(-sunOptDepth * 1.35);
            float powder = 1.0 - exp(-sunOptDepth * 2.6);
            float multiScatter = max(beer, exp(-sunOptDepth * 0.32) * 0.38);
            float lightEnergy = mix(multiScatter, multiScatter * (0.60 + 0.85 * powder), 0.62);

            float hNorm = saturate((p.y - CLOUD_BASE_Y) / CLOUD_THICK);
            vec3 direct = sunLight * lightEnergy * phase * (0.72 + 0.48 * hNorm);
            // Sunset fiery amber-rose glow on cloud undersides & edges
            direct += vec3(1.35, 0.38, 0.14) * sunsetFactor * exp(-sunOptDepth * 0.45) * 0.55 * (1.0 - rainStrength);

            vec3 baseShadow = mix(vec3(0.08, 0.13, 0.24), vec3(0.10, 0.11, 0.14), rainStrength) * (0.18 + 0.82 * dayFactor);
            vec3 ambient = mix(baseShadow + groundAmb * 0.35, skyAmb * 0.92, hNorm);
            vec3 sampleColor = direct + ambient;

            float stepTrans = exp(-dens * stepLen);
            accumLight += transmittance * sampleColor * (1.0 - stepTrans);
            transmittance *= stepTrans;

            if (transmittance < 0.02) break;
        }
    }

    // Smooth aerial perspective fade toward far horizon
    float horizonFade = smoothstep(0.008, 0.14, rayDirWorld.y);
    vec3 horizonSky = evalOverworldSky(vec3(rayDirWorld.x, 0.04, rayDirWorld.z), sunDir, moonDir, rainStrength, timeSec, false);
    float alpha = (1.0 - transmittance) * horizonFade;
    accumLight = mix(horizonSky * alpha, accumLight * horizonFade, smoothstep(0.01, 0.18, rayDirWorld.y));

    return vec4(accumLight, 1.0 - alpha);
}

#endif
