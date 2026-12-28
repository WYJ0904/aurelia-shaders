#ifndef AURELIA_VOLUMETRICS_GLSL
#define AURELIA_VOLUMETRICS_GLSL

#include "/lib/atmosphere.glsl"
#include "/lib/clouds.glsl"
#include "/lib/water.glsl"
#include "/lib/nether.glsl"
#include "/lib/end.glsl"

// =============================================================================
// Aurelia Shaders - Volumetric Godrays, Underwater Tyndall Beams & Dimension Fog
// =============================================================================

// Overworld Volumetric Godrays (forest shafts, cloud beams, atmospheric mist)
vec4 computeOverworldVolumetrics(
    sampler2D shadowTex0,
    vec3 startFeet,
    vec3 endFeet,
    float linearDist,
    bool isSky,
    vec3 camPos,
    vec3 sunDir,
    vec3 moonDir,
    mat4 shadowMV,
    mat4 shadowProj,
    float rainStrength,
    float timeSec,
    float dither
) {
    #if VOLUMETRIC_QUALITY == 0
        const int STEPS = 6;
    #elif VOLUMETRIC_QUALITY == 1
        const int STEPS = 12;
    #elif VOLUMETRIC_QUALITY == 2
        const int STEPS = 20;
    #else
        const int STEPS = 32;
    #endif

    vec3 rayDir = normalize(endFeet - startFeet);
    float maxDist = min(linearDist, isSky ? shadowDistance * 0.95 : min(linearDist, shadowDistance * 0.95));
    if (maxDist <= 0.5) return vec4(0.0, 0.0, 0.0, 1.0);

    bool isDay = (sunDir.y > -0.02);
    vec3 lightDir = isDay ? sunDir : moonDir;
    vec3 lightCol = isDay ? getSunColor(sunDir, rainStrength) : getMoonColor(moonDir, rainStrength) * 1.4;

    float dayFactor, sunsetFactor, nightFactor;
    getTimeFactors(sunDir, dayFactor, sunsetFactor, nightFactor);

    float cosTheta = dot(rayDir, lightDir);
    // Crisp forward-scattering Mie shafts + subtle isotropic mist
    float phase = hgPhase(cosTheta, 0.72) * 3.2 + hgPhase(cosTheta, 0.20) * 0.45;
    // Extra golden shafts at sunrise/sunset!
    float timeBoost = mix(0.65, 1.65, sunsetFactor) * mix(1.0, 1.55, rainStrength);

    float stepLen = maxDist / float(STEPS);
    vec3 accum = vec3(0.0);
    float transmittance = 1.0;

    // Base mist density (slightly thicker in valleys & rain)
    float baseDensity = 0.0030 * FOG_DENSITY * timeBoost;

    for (int i = 0; i < STEPS; i++) {
        float t = (float(i) + dither) * stepLen;
        vec3 sampleFeet = startFeet + rayDir * t;
        vec3 sampleWorld = sampleFeet + camPos;

        // Height-exponential density: thicker near terrain/forest floor, thin high up
        float heightFactor = exp(-max(sampleWorld.y - 64.0, 0.0) * 0.018);
        float dens = baseDensity * (0.28 + 0.72 * heightFactor);

        // Shadow visibility test for genuine tree-canopy & mountain godrays!
        vec4 sClip = shadowProj * (shadowMV * vec4(sampleFeet, 1.0));
        vec3 sUV = distortShadowPos(sClip.xyz) * 0.5 + 0.5;
        float shadowVis = 1.0;
        if (all(greaterThan(sUV.xy, vec2(0.002))) && all(lessThan(sUV.xy, vec2(0.998))) && sUV.z < 0.999) {
            float sDepth = texture(shadowTex0, sUV.xy).r;
            shadowVis = step(sUV.z - 0.0008, sDepth);
        }

        // Cloud shafts!
        float cloudVis = getCloudShadow(sampleWorld, lightDir, timeSec, rainStrength);
        float vis = shadowVis * cloudVis;

        float stepTrans = exp(-dens * stepLen);
        vec3 inScatter = lightCol * (vis * phase * 0.28);
        accum += transmittance * inScatter * (1.0 - stepTrans);
        transmittance *= stepTrans;
    }

    return vec4(accum, transmittance);
}

// Underwater Volumetric Tyndall Shafts + Depth-Aware Clear Turquoise/Sapphire Fog!
// Designed to NEVER make underwater dark, muddy, or unplayable!
vec4 computeUnderwaterVolumetrics(
    sampler2D shadowTex0,
    vec3 startFeet,
    vec3 endFeet,
    float linearDist,
    vec3 camPos,
    vec3 sunDir,
    vec3 moonDir,
    mat4 shadowMV,
    mat4 shadowProj,
    float rainStrength,
    float timeSec,
    float dither
) {
    #if VOLUMETRIC_QUALITY == 0
        const int STEPS = 8;
    #elif VOLUMETRIC_QUALITY == 1
        const int STEPS = 14;
    #elif VOLUMETRIC_QUALITY == 2
        const int STEPS = 20;
    #else
        const int STEPS = 28;
    #endif

    vec3 rayDir = normalize(endFeet - startFeet);
    float marchDist = min(linearDist, 72.0);
    float stepLen = marchDist / float(STEPS);

    bool isDay = (sunDir.y > -0.02);
    vec3 lightDir = isDay ? sunDir : moonDir;
    vec3 sunCol = isDay ? getSunColor(sunDir, rainStrength) : getMoonColor(moonDir, rainStrength) * 1.6;
    vec3 skyAmb, groundAmb;
    getOverworldAmbient(sunDir, moonDir, rainStrength, skyAmb, groundAmb);

    float cosTheta = dot(rayDir, lightDir);
    float phase = hgPhase(cosTheta, 0.68) * 3.4 + 0.25;

    // Gentle spectral extinction so players can comfortably explore deep oceans!
    vec3 sigmaExt = vec3(0.055, 0.024, 0.017) / max(WATER_CLARITY, 0.35);
    vec3 waterTint = vec3(0.16, 0.62, 0.72);

    vec3 accum = vec3(0.0);
    vec3 transmittance = vec3(1.0);

    for (int i = 0; i < STEPS; i++) {
        float t = (float(i) + dither) * stepLen;
        vec3 sampleFeet = startFeet + rayDir * t;
        vec3 sampleWorld = sampleFeet + camPos;

        // Depth below sea level (~62) gracefully dims shafts in deep trenches without turning pitch black
        float subDepth = max(63.0 - sampleWorld.y, 0.0);
        float depthAtten = exp(-subDepth * 0.032);

        // Shadow map + animated caustic curtains = vivid Tyndall underwater sunbeams!
        vec4 sClip = shadowProj * (shadowMV * vec4(sampleFeet, 1.0));
        vec3 sUV = distortShadowPos(sClip.xyz) * 0.5 + 0.5;
        float shadowVis = 1.0;
        if (all(greaterThan(sUV.xy, vec2(0.002))) && all(lessThan(sUV.xy, vec2(0.998))) && sUV.z < 0.999) {
            float sDepth = texture(shadowTex0, sUV.xy).r;
            shadowVis = step(sUV.z - 0.001, sDepth);
        }

        // Animated surface wave rays creating shimmering Tyndall curtains!
        float rayCurtain = 0.55 + 0.45 * computeWaterCaustics(sampleWorld, lightDir, timeSec);
        vec3 shaft = sunCol * waterTint * shadowVis * rayCurtain * phase * depthAtten * 0.20 * UNDERWATER_GODRAYS_STRENGTH;
        vec3 ambScatter = (skyAmb * 0.32 + vec3(0.012, 0.038, 0.052)) * waterTint * mix(0.35, 1.0, depthAtten);

        vec3 stepTrans = exp(-sigmaExt * stepLen);
        accum += transmittance * (shaft + ambScatter) * (1.0 - stepTrans);
        transmittance *= stepTrans;
    }

    // Approximate scalar transmittance for alpha channel, plus we return tinted fog
    float avgTrans = dot(transmittance, vec3(0.3333));
    return vec4(accum, avgTrans);
}

// Nether Spatially Layered Volumetric Thermal Fog (biome-adaptive, rises from lava sea!)
vec4 computeNetherVolumetrics(
    vec3 startFeet,
    vec3 endFeet,
    float linearDist,
    vec3 camPos,
    vec3 vanillaFogSRGB,
    float timeSec,
    float dither
) {
    NetherBiomePalette p = getNetherPalette(vanillaFogSRGB);

    #if VOLUMETRIC_QUALITY == 0
        const int STEPS = 6;
    #elif VOLUMETRIC_QUALITY == 1
        const int STEPS = 12;
    #else
        const int STEPS = 18;
    #endif

    vec3 rayDir = normalize(endFeet - startFeet);
    float marchDist = min(linearDist, 180.0);
    float stepLen = marchDist / float(STEPS);

    vec3 accum = vec3(0.0);
    float transmittance = 1.0;

    for (int i = 0; i < STEPS; i++) {
        float t = (float(i) + dither) * stepLen;
        vec3 sampleWorld = startFeet + rayDir * t + camPos;

        // Rising 3D volumetric smoke/heat plumes!
        vec3 noiseP = sampleWorld * 0.038 + vec3(timeSec * 0.06, -timeSec * 0.16, timeSec * 0.04);
        float plume = fbm3D(noiseP, 2);

        // Thicker luminous thermal mist near lava sea level (y = 31) while keeping rich volcanic contrast!
        float lavaLayer = exp(-abs(sampleWorld.y - 34.0) / 24.0);
        float dens = (0.0052 + 0.0075 * lavaLayer) * (0.60 + 0.75 * plume) * p.fogDensityMul * FOG_DENSITY;

        // Color shifts smoothly from glowing molten ember near lava to deep biome haze higher up
        vec3 fogCol = mix(p.fogBase * 1.10, p.scatterTint * 0.34, lavaLayer * 0.65);

        float stepTrans = exp(-dens * stepLen);
        accum += transmittance * fogCol * (1.0 - stepTrans);
        transmittance *= stepTrans;
    }

    return vec4(accum, transmittance);
}

// End Dimension Abyssal Spatial Depth Fog
vec4 computeEndVolumetrics(
    vec3 startFeet,
    vec3 endFeet,
    float linearDist,
    vec3 camPos,
    float timeSec,
    float dither
) {
    #if VOLUMETRIC_QUALITY == 0
        const int STEPS = 6;
    #else
        const int STEPS = 12;
    #endif

    vec3 rayDir = normalize(endFeet - startFeet);
    float marchDist = min(linearDist, 240.0);
    float stepLen = marchDist / float(STEPS);

    vec3 accum = vec3(0.0);
    float transmittance = 1.0;

    for (int i = 0; i < STEPS; i++) {
        float t = (float(i) + dither) * stepLen;
        vec3 sampleWorld = startFeet + rayDir * t + camPos;

        // Swirling cosmic mist layer around y = 30..65 & deep void below y = 30
        float voidLayer = exp(-max(sampleWorld.y - 24.0, 0.0) / 36.0);
        float mistNoise = fbm3D(sampleWorld * 0.025 + vec3(timeSec * 0.04, 0.0, -timeSec * 0.03), 2);
        float dens = (0.0038 + 0.0075 * voidLayer) * (0.65 + 0.70 * mistNoise) * FOG_DENSITY;

        vec3 mistCol = mix(vec3(0.055, 0.032, 0.110), vec3(0.018, 0.010, 0.042), voidLayer) * END_NEBULA_INTENSITY;
        // Subtle celestial forward scatter toward Void Eclipse
        float eclipseGlow = hgPhase(dot(rayDir, END_KEY_DIR), 0.55) * 0.35;
        mistCol += vec3(0.28, 0.16, 0.48) * eclipseGlow * (1.0 - voidLayer * 0.6);

        float stepTrans = exp(-dens * stepLen);
        accum += transmittance * mistCol * (1.0 - stepTrans);
        transmittance *= stepTrans;
    }

    return vec4(accum, transmittance);
}

#endif
