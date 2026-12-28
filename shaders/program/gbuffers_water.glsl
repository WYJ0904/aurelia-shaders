// =============================================================================
// Aurelia Shaders - Water, Clear/Stained Glass, Ice & Portal Translucent Pass
// True Refraction, Beer-Lambert Depth Absorption, Caustics, Fresnel & SSR!
// =============================================================================

#include "/lib/common.glsl"
#include "/lib/pbr.glsl"
#include "/lib/atmosphere.glsl"
#include "/lib/clouds.glsl"
#include "/lib/water.glsl"
#include "/lib/shadows.glsl"
#include "/lib/reflections.glsl"
#include "/lib/lighting.glsl"
#include "/lib/nether.glsl"
#include "/lib/end.glsl"

#ifdef VERTEX_SHADER

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform vec3 cameraPosition;
uniform float frameTimeCounter;
uniform float rainStrength;
uniform float viewWidth;
uniform float viewHeight;
uniform int frameCounter;

in vec4 mc_Entity;
in vec3 at_midBlock;

out vec2 vTexCoord;
out vec2 vLmCoord;
out vec4 vColor;
out vec3 vViewNormal;
out vec3 vViewPos;
out vec3 vFeetPos;
flat out int vMatCode;

void main() {
    vTexCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    vec2 lmRaw = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    vLmCoord = saturate((lmRaw - 0.03125) / 0.9375);

    vColor = gl_Color;
    vMatCode = blockIdToMatCode(int(mc_Entity.x + 0.5));

    vec4 viewPos = gl_ModelViewMatrix * gl_Vertex;
    vec3 feetPos = (gbufferModelViewInverse * viewPos).xyz;
    vec3 worldPos = feetPos + cameraPosition;

    // Gentle real-time vertex swell on water surfaces!
    #if WATER_WAVES_ENABLED == 1
    if (vMatCode == MAT_WATER) {
        float waveY = evalWaterWaveHeight(worldPos.xz, frameTimeCounter, rainStrength) * 0.85;
        // Slightly lower surface peak so water sits cleanly within block shorelines
        feetPos.y += waveY - 0.035;
        viewPos = gbufferModelView * vec4(feetPos, 1.0);
    }
    #endif

    vViewPos = viewPos.xyz;
    vFeetPos = feetPos;
    vViewNormal = normalize(gl_NormalMatrix * gl_Normal);

    vec4 clipPos = gl_ProjectionMatrix * viewPos;
    #if TAA_ENABLED == 1
        clipPos.xy += getTAAJitter(frameCounter, viewWidth, viewHeight) * clipPos.w;
    #endif
    gl_Position = clipPos;
}

#endif

#ifdef FRAGMENT_SHADER

uniform sampler2D gtexture;
uniform sampler2D colortex4;      // Lit Opaque Scene HDR Snapshot (for Refraction & SSR!)
uniform sampler2D depthtex1;      // Opaque Scene Depth (behind water/glass!)
uniform sampler2D shadowtex0;
uniform sampler2D shadowtex1;
uniform sampler2D shadowcolor0;
uniform sampler3D voxelLightTexA;
uniform sampler3D voxelLightTexB;

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferProjection;
uniform mat4 gbufferProjectionInverse;
uniform mat4 shadowModelView;
uniform mat4 shadowProjection;

uniform vec3 cameraPosition;
uniform vec3 sunPosition;
uniform vec3 moonPosition;
uniform vec3 fogColor;
uniform float viewWidth;
uniform float viewHeight;
uniform float frameTimeCounter;
uniform float rainStrength;
uniform float wetness;
uniform int frameCounter;
uniform int isEyeInWater;
uniform int heldItemId;
uniform int heldItemId2;
uniform int heldBlockLightValue;
uniform int heldBlockLightValue2;

in vec2 vTexCoord;
in vec2 vLmCoord;
in vec4 vColor;
in vec3 vViewNormal;
in vec3 vViewPos;
in vec3 vFeetPos;
flat in int vMatCode;

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 outColor;

vec3 evalDimensionEnvSky(vec3 dirWorld, vec3 sunDir, vec3 moonDir, float dither) {
    #ifdef DIMENSION_NETHER
        return evalNetherSky(dirWorld, fogColor, frameTimeCounter);
    #elif defined(DIMENSION_END)
        return evalEndSky(dirWorld, frameTimeCounter, true);
    #else
        vec3 sky = evalOverworldSky(dirWorld, sunDir, moonDir, rainStrength, frameTimeCounter, true);
        if (dirWorld.y > 0.01) {
            vec4 clouds = renderVolumetricClouds(cameraPosition, dirWorld, sunDir, moonDir, rainStrength, frameTimeCounter, dither);
            sky = sky * clouds.a + clouds.rgb;
        }
        return sky;
    #endif
}

void main() {
    vec2 screenUV = gl_FragCoord.xy / vec2(viewWidth, viewHeight);
    float dither = temporalIGN(gl_FragCoord.xy, frameCounter);

    vec4 tex = texture(gtexture, vTexCoord) * vColor;
    vec3 flatN_view = normalize(vViewNormal);
    vec3 flatN_world = normalize(mat3(gbufferModelViewInverse) * flatN_view);
    vec3 worldPos = vFeetPos + cameraPosition;

    vec3 V_view  = normalize(-vViewPos);
    vec3 V_world = normalize(mat3(gbufferModelViewInverse) * V_view);

    vec3 sunDir  = normalize(mat3(gbufferModelViewInverse) * normalize(sunPosition));
    vec3 moonDir = normalize(mat3(gbufferModelViewInverse) * normalize(moonPosition));
    bool isDay   = (sunDir.y > -0.02);
    vec3 lightDir = isDay ? sunDir : moonDir;

    float dayFactor = 1.0, sunsetFactor = 0.0, nightFactor = 0.0;
    #ifdef DIMENSION_OVERWORLD
        getTimeFactors(sunDir, dayFactor, sunsetFactor, nightFactor);
    #endif

    // Opaque geometry behind this translucent fragment
    float opaqueDepth = texture(depthtex1, screenUV).r;
    vec3 opaqueViewPos = screenToView(vec3(screenUV, opaqueDepth), gbufferProjectionInverse);
    float thicknessView = max(length(opaqueViewPos) - length(vViewPos), 0.0);

    // =========================================================================
    // 1. WATER SURFACE RENDERING (Dynamic Waves, Refraction, Caustics, Fresnel, SSR)
    // =========================================================================
    if (vMatCode == MAT_WATER) {
        vec3 N_world = computeWaterNormalWorld(worldPos, flatN_world, frameTimeCounter, rainStrength, vLmCoord.y);
        // Flip normal if viewing water surface from underneath!
        if (isEyeInWater == 1 && dot(N_world, V_world) < 0.0) {
            N_world = -N_world;
        }
        vec3 N_view = normalize(mat3(gbufferModelView) * N_world);

        float NoV = max(dot(N_world, V_world), 0.001);
        float fresnel = waterFresnel(NoV);

        // Refracted UV based on wave normal perturbation & water depth (clamped safely to avoid foreground bleed!)
        vec2 refractDelta = (N_view.xy - flatN_view.xy) * (0.045 * WATER_REFRACTION_STRENGTH) * smoothstep(0.0, 1.2, thicknessView);
        vec2 refractUV = clamp(screenUV + refractDelta, vec2(0.002), vec2(0.998));

        // Guard against refracting foreground objects closer than the water surface!
        float refractDepth = texture(depthtex1, refractUV).r;
        vec3 refractViewPos = screenToView(vec3(refractUV, refractDepth), gbufferProjectionInverse);
        float waterDepth = max(length(refractViewPos) - length(vViewPos), 0.0);
        if (length(refractViewPos) <= length(vViewPos) + 0.02) {
            refractUV = screenUV;
            refractViewPos = opaqueViewPos;
            waterDepth = thicknessView;
        }

        vec3 refractedScene = texture(colortex4, refractUV).rgb;

        // Add subtle refracted water-bottom caustics when looking from above into sunlit shallow/medium water!
        #if CAUSTICS_ENABLED == 1
        #ifdef DIMENSION_OVERWORLD
        if (isEyeInWater == 0 && refractDepth < 0.9999 && sunDir.y > 0.03) {
            vec3 bedFeet = viewToFeet(refractViewPos, gbufferModelViewInverse);
            vec3 bedWorld = bedFeet + cameraPosition;
            float caustic = computeWaterCaustics(bedWorld, sunDir, frameTimeCounter);
            vec3 sunCol = getSunColor(sunDir, rainStrength);
            float shadowVis = 1.0;
            vec4 sClip = shadowProjection * (shadowModelView * vec4(bedFeet + vec3(0.0, 0.15, 0.0), 1.0));
            vec3 sUV = distortShadowPos(sClip.xyz) * 0.5 + 0.5;
            if (all(greaterThan(sUV.xy, vec2(0.002))) && all(lessThan(sUV.xy, vec2(0.998))) && sUV.z < 0.999) {
                shadowVis = step(sUV.z - 0.0015, texture(shadowtex1, sUV.xy).r);
            }
            float depthFade = exp(-waterDepth * 0.11) * smoothstep(0.05, 0.45, waterDepth);
            refractedScene += refractedScene * caustic * sunCol * 0.24 * shadowVis * depthFade * vLmCoord.y;
        }
        #endif
        #endif

        // Beer-Lambert depth absorption & turquoise/sapphire volume scattering!
        vec3 transmittance = computeWaterTransmittance(waterDepth);
        vec3 sunCol = vec3(0.0);
        vec3 skyAmb = vec3(0.04, 0.07, 0.12);
        #ifdef DIMENSION_OVERWORLD
            sunCol = isDay ? getSunColor(sunDir, rainStrength) : getMoonColor(moonDir, rainStrength);
            vec3 groundAmb;
            getOverworldAmbient(sunDir, moonDir, rainStrength, skyAmb, groundAmb);
        #elif defined(DIMENSION_NETHER)
            skyAmb = getNetherPalette(fogColor).fogBase;
        #elif defined(DIMENSION_END)
            skyAmb = vec3(0.08, 0.05, 0.16);
        #endif

        vec3 waterScatter = computeWaterScatterColor(skyAmb, sunCol, dayFactor, vLmCoord.y);
        // Subtle biome water tint influence from vanilla vertex color (swamps vs tropical oceans!)
        vec3 biomeTint = mix(vec3(1.0), toLinear(vColor.rgb) * 1.35, 0.35);
        vec3 underwaterColor = refractedScene * transmittance + waterScatter * biomeTint * (1.0 - transmittance);

        // Reflections: Screen-Space Reflections + Sky/Cloud/Dimension fallback!
        vec3 reflDirWorld = reflect(-V_world, N_world);
        vec3 envRefl = evalDimensionEnvSky(reflDirWorld, sunDir, moonDir, dither);
        // Modulate sky reflection by skylight so underground cave lakes don't reflect daylight sky!
        #ifdef DIMENSION_OVERWORLD
            envRefl *= mix(0.04, 1.0, smoothstep(0.05, 0.85, vLmCoord.y));
        #endif

        SSRResult ssr = traceSSR(colortex4, depthtex1, vViewPos, N_view, 0.03, gbufferProjection, gbufferProjectionInverse, dither);
        vec3 reflectionCol = mix(envRefl, ssr.color, ssr.confidence);

        // Crisp physical sun/moon GGX specular glints dancing across water ripples!
        vec3 specGlint = vec3(0.0);
        #ifdef DIMENSION_OVERWORLD
            float cloudShadow = getCloudShadow(worldPos, lightDir, frameTimeCounter, rainStrength);
            vec3 shadowVis = sampleSoftShadow(shadowtex0, shadowtex1, shadowcolor0, vFeetPos, flatN_world, lightDir, shadowModelView, shadowProjection, dither, false);
            vec3 H = normalize(V_world + lightDir);
            float NoH = saturate(dot(N_world, H));
            float NoL = saturate(dot(N_world, lightDir));
            float VoH = saturate(dot(V_world, H));
            float D = D_GGX(NoH, 0.035 * 0.035);
            float G = V_SmithGGXCorrelated(NoV, NoL, 0.035 * 0.035);
            vec3 F = F_Schlick(VoH, vec3(0.02));
            specGlint = D * G * F * sunCol * NoL * shadowVis * cloudShadow * 1.15;
        #endif

        // Handheld torch glint on water surface!
        specGlint += evalDualHandheldLights(
            depthtex1, vViewPos, vFeetPos, N_world, V_world,
            vec3(0.02), 0.06, 0.0, 0.02,
            heldItemId, heldBlockLightValue, heldItemId2, heldBlockLightValue2,
            gbufferModelViewInverse, gbufferProjection, gbufferProjectionInverse,
            frameTimeCounter, dither
        ) * 1.8;

        // Subtle shoreline & contact foam where water meets land/rocks
        float foamEdge = (1.0 - smoothstep(0.02, 0.34, waterDepth)) * smoothstep(0.55, 0.92, flatN_world.y);
        float foamNoise = smoothstep(0.40, 0.72, fbm2D(worldPos.xz * 2.8 + vec2(frameTimeCounter * 0.35), 2));
        float foam = foamEdge * foamNoise * 0.42;
        vec3 foamColor = (skyAmb * 0.65 + sunCol * 0.35) * 0.85;

        // Total Internal Reflection (Snell's Window!) when viewing water surface from underwater!
        if (isEyeInWater == 1) {
            float snellMask = smoothstep(0.58, 0.78, 1.0 - NoV);
            fresnel = mix(fresnel, 0.95, snellMask);
            reflectionCol = mix(reflectionCol, waterScatter * 1.8, snellMask * 0.65);
        }

        vec3 finalWater = mix(underwaterColor, reflectionCol, saturate(fresnel * 1.08)) + specGlint;
        finalWater = mix(finalWater, foamColor, foam);

        outColor = vec4(max(finalWater, vec3(0.0)), 1.0);
        return;
    }

    // =========================================================================
    // 2. CLEAR GLASS, STAINED GLASS, ICE, SLIME/HONEY & NETHER PORTALS
    // =========================================================================
    if (vMatCode == MAT_GLASS_CLEAR || vMatCode == MAT_GLASS_STAINED || vMatCode == MAT_ICE || vMatCode == MAT_SLIME_HONEY || vMatCode == MAT_PORTAL) {
        vec3 bgScene = texture(colortex4, screenUV).rgb;

        if (vMatCode == MAT_PORTAL) {
            // Swirling mystical violet-magenta Nether Portal with internal distortion!
            vec2 portalWarp = vec2(
                sin(worldPos.y * 4.2 + frameTimeCounter * 3.1),
                cos(worldPos.x * 4.2 + worldPos.z * 4.2 - frameTimeCounter * 2.6)
            ) * 0.012;
            vec3 warpedBg = texture(colortex4, clamp(screenUV + portalWarp, vec2(0.002), vec2(0.998))).rgb;
            vec3 portalGlow = toLinear(tex.rgb) * vec3(1.15, 0.55, 1.45) * 2.8;
            outColor = vec4(mix(warpedBg * vec3(0.65, 0.30, 0.95), portalGlow, 0.72), 1.0);
            return;
        }

        // Subtle glass/ice refraction micro-distortion
        float refractAmt = (vMatCode == MAT_ICE) ? 0.018 : ((vMatCode == MAT_SLIME_HONEY) ? 0.022 : 0.008);
        vec3 N_world = flatN_world;
        if (vMatCode == MAT_ICE) {
            // Subtle frozen crystalline surface micro-normal
            float h1 = fbm2D(worldPos.xz * 2.5 + worldPos.y * 1.7, 2);
            float h2 = fbm2D(worldPos.xz * 2.5 + worldPos.y * 1.7 + 0.15, 2);
            N_world = normalize(flatN_world + vec3(h1 - 0.5, 0.0, h2 - 0.5) * 0.08);
        }
        vec3 N_view = normalize(mat3(gbufferModelView) * N_world);

        // Refract background scene cleanly (checking depth so we never pull foreground objects!)
        vec2 refractOff = (N_view.xy * 0.45 + (vec2(valueNoise2D(worldPos.xy * 4.0 + worldPos.z * 4.0)) - 0.5) * 0.15) * refractAmt;
        vec2 rUV = clamp(screenUV + refractOff, vec2(0.002), vec2(0.998));
        float rDepth = texture(depthtex1, rUV).r;
        vec3 rViewPos = screenToView(vec3(rUV, rDepth), gbufferProjectionInverse);
        if (length(rViewPos) > length(vViewPos) + 0.01) {
            bgScene = texture(colortex4, rUV).rgb;
        }

        float NoV = max(abs(dot(N_world, V_world)), 0.001);
        // Physical Glass Fresnel (IOR 1.52 -> F0 = 0.043)
        float glassF0 = (vMatCode == MAT_ICE) ? 0.032 : 0.048;
        float fresnel = (glassF0 + (1.0 - glassF0) * pow(1.0 - NoV, 5.0)) * GLASS_REFLECTION_STRENGTH;
        fresnel = saturate(fresnel);

        vec3 glassAlbedo = toLinear(tex.rgb);
        float texAlpha = tex.a;

        // Distinguish Clear Glass vs Stained Glass vs Ice!
        vec3 transmitted;
        if (vMatCode == MAT_GLASS_CLEAR) {
            // Clear glass: crisp white edge mullions where texAlpha > 0.25, crystal-clear center!
            vec3 edgeColor = glassAlbedo * (0.35 + 0.65 * vLmCoord.y);
            transmitted = mix(bgScene * 0.96, edgeColor, smoothstep(0.18, 0.85, texAlpha) * 0.72);
        } else if (vMatCode == MAT_GLASS_STAINED) {
            // Stained glass: rich subtractive Beer-Lambert color filtration + soft edge glow!
            vec3 stainFilter = mix(vec3(1.0), glassAlbedo * 1.45, saturate(texAlpha * 1.15));
            transmitted = bgScene * stainFilter + glassAlbedo * (0.14 * texAlpha * (0.3 + 0.7 * vLmCoord.y));
        } else if (vMatCode == MAT_ICE) {
            // Translucent frosty ice with cool cyan-blue internal scatter
            vec3 iceTint = mix(vec3(1.0), glassAlbedo * vec3(0.85, 0.96, 1.12), 0.55);
            transmitted = mix(bgScene * iceTint, glassAlbedo * 0.65, saturate(texAlpha * 0.52));
        } else {
            // Slime & Honey blocks
            transmitted = mix(bgScene * glassAlbedo * 1.3, glassAlbedo * 0.65, saturate(texAlpha * 0.65));
        }

        // Glass / Ice environment reflection + Screen-Space Reflection!
        vec3 reflDirWorld = reflect(-V_world, N_world);
        vec3 envRefl = evalDimensionEnvSky(reflDirWorld, sunDir, moonDir, dither);
        #ifdef DIMENSION_OVERWORLD
            envRefl *= mix(0.06, 1.0, smoothstep(0.05, 0.85, vLmCoord.y));
        #endif

        float rough = (vMatCode == MAT_ICE) ? 0.14 : 0.04;
        SSRResult ssr = traceSSR(colortex4, depthtex1, vViewPos, N_view, rough, gbufferProjection, gbufferProjectionInverse, dither);
        vec3 reflCol = mix(envRefl, ssr.color, ssr.confidence);

        // Crisp sun/moon + handheld specular glint on glass panes!
        vec3 glassSpec = vec3(0.0);
        #ifdef DIMENSION_OVERWORLD
            vec3 sunCol = isDay ? getSunColor(sunDir, rainStrength) : getMoonColor(moonDir, rainStrength);
            vec3 H = normalize(V_world + lightDir);
            float NoH = saturate(dot(N_world, H));
            float NoL = saturate(dot(N_world, lightDir));
            float D = D_GGX(NoH, 0.045 * 0.045);
            float G = V_SmithGGXCorrelated(NoV, NoL, 0.045 * 0.045);
            glassSpec = D * G * fresnel * sunCol * NoL * 0.65 * vLmCoord.y;
        #endif

        glassSpec += evalDualHandheldLights(
            depthtex1, vViewPos, vFeetPos, N_world, V_world,
            vec3(0.05), 0.08, 0.0, 0.05,
            heldItemId, heldBlockLightValue, heldItemId2, heldBlockLightValue2,
            gbufferModelViewInverse, gbufferProjection, gbufferProjectionInverse,
            frameTimeCounter, dither
        ) * 1.2;

        // Blend reflection cleanly over transmitted light using Fresnel!
        // At grazing angles, glass turns mirror-like; straight-on stays crystal clear!
        float reflWeight = saturate(fresnel * 1.15 + 0.03);
        vec3 finalGlass = mix(transmitted, reflCol, reflWeight) + glassSpec;

        outColor = vec4(max(finalGlass, vec3(0.0)), 1.0);
        return;
    }

    // Fallback for any other translucent block
    vec3 fallback = toLinear(tex.rgb) * (0.25 + 0.75 * max(vLmCoord.x, vLmCoord.y));
    outColor = vec4(fallback, tex.a);
}

#endif
