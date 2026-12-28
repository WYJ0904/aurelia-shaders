// =============================================================================
// Aurelia Shaders - Deferred Pass 1: Main Opaque PBR Lighting, Sky & Clouds
// Writes Lit HDR Scene to BOTH colortex0 & colortex4 (snapshot for water/SSR)
// Writes Reflective Material Info (wetness/roughness/normal) to colortex6 for SSR
// =============================================================================

#include "/lib/common.glsl"
#include "/lib/pbr.glsl"
#include "/lib/atmosphere.glsl"
#include "/lib/clouds.glsl"
#include "/lib/shadows.glsl"
#include "/lib/water.glsl"
#include "/lib/lighting.glsl"
#include "/lib/nether.glsl"
#include "/lib/end.glsl"

#ifdef VERTEX_SHADER

out vec2 vTexCoord;

void main() {
    vTexCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    gl_Position = ftransform();
}

#endif

#ifdef FRAGMENT_SHADER

uniform sampler2D colortex0;    // Albedo + SkyFlag
uniform sampler2D colortex1;    // Encoded Perturbed & Flat Normals
uniform sampler2D colortex2;    // Lightmap, MatCode, VanillaAO
uniform sampler2D colortex3;    // PBR Roughness, Metallic, Emission, F0
uniform sampler2D colortex5;    // GTAO (r)
uniform sampler2D depthtex0;
uniform sampler2D shadowtex0;
uniform sampler2D shadowtex1;
uniform sampler2D shadowcolor0;
uniform sampler3D voxelLightTexA;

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
uniform float frameTimeCounter;
uniform float rainStrength;
uniform float wetness;
uniform float nightVision;
uniform float blindness;
uniform float darknessFactor;
uniform int frameCounter;
uniform int isEyeInWater;
uniform int heldItemId;
uniform int heldItemId2;
uniform int heldBlockLightValue;
uniform int heldBlockLightValue2;

in vec2 vTexCoord;

/* RENDERTARGETS: 0,4,6 */
layout(location = 0) out vec4 outColor;
layout(location = 1) out vec4 outOpaqueSnapshot;
layout(location = 2) out vec4 outSSRHint; // rg: wet world normal oct, b: wet roughness, a: ssr reflectance mask

// Look up material porosity & SSS cleanly from compact matCode
void getMatExtraProps(int matCode, out float porosity, out float sss) {
    porosity = 0.45;
    sss = 0.0;
    if (matCode == MAT_METAL_IRON || matCode == MAT_METAL_GOLD || matCode == MAT_METAL_COPPER || matCode == MAT_METAL_NETHERITE) {
        porosity = 0.05;
    } else if (matCode == MAT_CRYSTAL_DIAMOND || matCode == MAT_CRYSTAL_EMERALD || matCode == MAT_CRYSTAL_MINERAL) {
        porosity = 0.05; sss = 0.12;
    } else if (matCode == MAT_POLISHED_STONE) {
        porosity = 0.18;
    } else if (matCode == MAT_WOOD) {
        porosity = 0.72;
    } else if (matCode == MAT_ROUGH_STONE) {
        porosity = 0.48;
    } else if (matCode == MAT_SOIL_ORGANIC) {
        porosity = 0.82;
    } else if (matCode == MAT_SNOW) {
        porosity = 0.0; sss = 0.45;
    } else if (isFoliageMat(matCode)) {
        porosity = 0.50; sss = 0.65;
    }
}

void main() {
    float depth = texture(depthtex0, vTexCoord).r;
    float dither = temporalIGN(gl_FragCoord.xy, frameCounter);

    vec3 sunDir  = normalize(mat3(gbufferModelViewInverse) * normalize(sunPosition));
    vec3 moonDir = normalize(mat3(gbufferModelViewInverse) * normalize(moonPosition));

    // =========================================================================
    // SKY RENDERING (Depth >= 0.99999)
    // =========================================================================
    if (depth >= 0.99999) {
        vec3 viewRay = normalize(screenToView(vec3(vTexCoord, 1.0), gbufferProjectionInverse));
        vec3 dirWorld = normalize(mat3(gbufferModelViewInverse) * viewRay);
        vec3 skyCol = vec3(0.0);

        #ifdef DIMENSION_NETHER
            skyCol = evalNetherSky(dirWorld, fogColor, frameTimeCounter);
        #elif defined(DIMENSION_END)
            skyCol = evalEndSky(dirWorld, frameTimeCounter, true);
        #else
            skyCol = evalOverworldSky(dirWorld, sunDir, moonDir, rainStrength, frameTimeCounter, true);
            // Render Volumetric 3D Clouds over sky!
            vec4 clouds = renderVolumetricClouds(cameraPosition, dirWorld, sunDir, moonDir, rainStrength, frameTimeCounter, dither);
            skyCol = skyCol * clouds.a + clouds.rgb;
        #endif

        outColor          = vec4(max(skyCol, vec3(0.0)), 1.0);
        outOpaqueSnapshot = outColor;
        outSSRHint        = vec4(0.5, 0.5, 1.0, 0.0);
        return;
    }

    // =========================================================================
    // OPAQUE GEOMETRY RECONSTRUCTION
    // =========================================================================
    vec4 albedoData   = texture(colortex0, vTexCoord);
    vec4 normData     = texture(colortex1, vTexCoord);
    vec4 lightMatData = texture(colortex2, vTexCoord);
    vec4 pbrData      = texture(colortex3, vTexCoord);
    float gtao        = texture(colortex5, vTexCoord).r;

    vec3 viewPos   = screenToView(vec3(vTexCoord, depth), gbufferProjectionInverse);
    vec3 feetPos   = viewToFeet(viewPos, gbufferModelViewInverse);
    vec3 worldPos  = feetPos + cameraPosition;

    vec3 N_view     = decodeNormal(normData.rg);
    vec3 flatN_view = decodeNormal(normData.ba);
    vec3 N_world    = normalize(mat3(gbufferModelViewInverse) * N_view);
    vec3 flatN_world= normalize(mat3(gbufferModelViewInverse) * flatN_view);
    vec3 V_world    = normalize(-feetPos);

    float lmBlock   = lightMatData.r;
    float lmSky     = lightMatData.g;
    int   matCode   = int(lightMatData.b * 255.0 + 0.5);
    float vanillaAO = lightMatData.a;
    float ao        = mix(1.0, gtao * mix(0.45, 1.0, vanillaAO), (matCode == MAT_HAND) ? 0.15 : 1.0);

    vec3  albedo    = albedoData.rgb;
    float roughness = pbrData.r;
    float metallic  = pbrData.g;
    float emission  = pbrData.b;
    float f0Scalar  = pbrData.a;

    float porosity, sss;
    getMatExtraProps(matCode, porosity, sss);

    // =========================================================================
    // RAIN WETNESS & PUDDLES (Overworld outdoor surfaces!)
    // =========================================================================
    float puddleAmount = 0.0;
    #ifdef DIMENSION_OVERWORLD
        if (matCode != MAT_HAND && isEyeInWater == 0) {
            RainWetnessResult wetRes = applyRainWetness(
                albedo, N_world, flatN_world, roughness, metallic, f0Scalar, porosity,
                matCode, worldPos, lmSky, wetness, rainStrength, frameTimeCounter
            );
            albedo       = wetRes.albedo;
            N_world      = wetRes.normalWorld;
            roughness    = wetRes.roughness;
            f0Scalar     = wetRes.f0Scalar;
            puddleAmount = wetRes.puddleAmount;
        }
    #endif

    vec3 totalLight = vec3(0.0);

    // =========================================================================
    // DIMENSION-SPECIFIC DIRECT + INDIRECT AMBIENT + IBL LIGHTING
    // =========================================================================
    #ifdef DIMENSION_NETHER
        totalLight += evalNetherDirectAndAmbient(
            worldPos, N_world, V_world, albedo, roughness, metallic, f0Scalar, ao, fogColor
        );

        // Specular IBL reflection of glowing Nether cavern for metals, crystals & basalt!
        vec3 reflDir = reflect(-V_world, N_world);
        vec3 envSpec = evalNetherSky(reflDir, fogColor, frameTimeCounter);
        vec3 F0 = mix(vec3(f0Scalar), albedo, metallic);
        vec3 F_ibl = F_SchlickRoughness(max(dot(N_world, V_world), 0.0), F0, roughness);
        totalLight += envSpec * F_ibl * (1.0 - roughness * 0.72) * PBR_SPECULAR_INTENSITY * mix(0.35, 1.0, ao);

    #elif defined(DIMENSION_END)
        vec3 shadowVis = sampleSoftShadow(
            shadowtex0, shadowtex1, shadowcolor0, feetPos, flatN_world, END_KEY_DIR,
            shadowModelView, shadowProjection, dither, false
        );
        totalLight += evalEndDirectAndAmbient(
            worldPos, N_world, V_world, albedo, roughness, metallic, f0Scalar, ao, shadowVis
        );

        // Specular IBL reflection of End Void Nebula & Eclipse!
        vec3 reflDir = reflect(-V_world, N_world);
        vec3 envSpec = evalEndSky(reflDir, frameTimeCounter, false);
        vec3 F0 = mix(vec3(f0Scalar), albedo, metallic);
        vec3 F_ibl = F_SchlickRoughness(max(dot(N_world, V_world), 0.0), F0, roughness);
        totalLight += envSpec * F_ibl * (1.0 - roughness * 0.65) * PBR_SPECULAR_INTENSITY * mix(0.35, 1.0, ao);

    #else
        // OVERWORLD LIGHTING!
        bool isDay = (sunDir.y > -0.02);
        vec3 lightDir = isDay ? sunDir : moonDir;
        vec3 directCol = isDay ? getSunColor(sunDir, rainStrength) : getMoonColor(moonDir, rainStrength);

        float dayFactor, sunsetFactor, nightFactor;
        getTimeFactors(sunDir, dayFactor, sunsetFactor, nightFactor);

        // Soft PCSS/Poisson Shadows + Stained Glass Colored Shadows + Cloud Shadows!
        vec3 shadowVis = vec3(1.0);
        if (matCode != MAT_HAND) {
            shadowVis = sampleSoftShadow(
                shadowtex0, shadowtex1, shadowcolor0, feetPos, flatN_world, lightDir,
                shadowModelView, shadowProjection, dither, isFoliageMat(matCode)
            );
            float cloudShadow = getCloudShadow(worldPos, lightDir, frameTimeCounter, rainStrength);
            shadowVis *= cloudShadow;
        } else {
            shadowVis = vec3(smoothstep(0.15, 0.85, lmSky));
        }

        // Direct PBR Cook-Torrance Sun/Moon Illumination
        vec3 directBRDF = evalDirectPBR(N_world, V_world, lightDir, albedo, roughness, metallic, f0Scalar);
        totalLight += directBRDF * directCol * shadowVis;

        // Subsurface Scattering (SSS) for backlit sunlit leaves, tall grass, snow & crystals!
        if (sss > 0.01) {
            float backLight = pow(saturate(dot(V_world, -lightDir + N_world * 0.35)), 2.5);
            float wrapDiff = saturate(dot(N_world, lightDir) * 0.45 + 0.55);
            vec3 sssTint = isFoliageMat(matCode) ? (albedo * vec3(1.25, 1.35, 0.65)) : albedo;
            totalLight += sssTint * directCol * (backLight * 0.55 + wrapDiff * 0.18) * sss * shadowVis * INV_PI;
        }

        // Dynamic Underwater Caustics on submerged ocean floor & underwater blocks when camera is underwater!
        #if CAUSTICS_ENABLED == 1
        if (isEyeInWater == 1 && isDay && sunDir.y > 0.04) {
            float caustic = computeWaterCaustics(worldPos, sunDir, frameTimeCounter);
            float upMask = saturate(flatN_world.y * 0.65 + 0.35);
            float depthFade = exp(-max(63.0 - worldPos.y, 0.0) * 0.045);
            totalLight += albedo * INV_PI * caustic * directCol * shadowVis * 0.62 * upMask * depthFade * lmSky;
        }
        #endif

        // Hemisphere Sky + Ground Indirect Ambient Illumination (rich blue shadow fill vs crisp warm sunlight!)
        vec3 skyAmb, groundAmb;
        getOverworldAmbient(sunDir, moonDir, rainStrength, skyAmb, groundAmb);
        float skyFactor = pow(saturate(lmSky), 1.65);
        float upNorm = saturate(N_world.y * 0.5 + 0.5);
        vec3 hemiAmbient = mix(groundAmb * 0.85, skyAmb * 0.92, upNorm) * skyFactor;

        // Subtle warm bounced sunlight GI on shaded outdoor faces (keeps shadow areas luminous & natural!)
        vec3 sunBounceGI = directCol * 0.042 * skyFactor * mix(0.60, 1.0, saturate(-dot(N_world, lightDir) * 0.5 + 0.5));
        // Subtle minimum cave ambient so deep unlit caves remain readable yet dramatic
        vec3 caveBase = vec3(0.007, 0.010, 0.017) * mix(1.0, 2.2, nightFactor);

        vec3 indirectDiffuse = albedo * INV_PI * (1.0 - metallic) * (hemiAmbient * 1.08 + sunBounceGI + caveBase);
        totalLight += indirectDiffuse * mix(0.22, 1.0, ao);

        // Specular Environment IBL (Metals, Crystals, Polished Stone, Wet Surfaces & Rain Puddles!)
        if (roughness < 0.72 || metallic > 0.1 || puddleAmount > 0.01) {
            vec3 reflDir = reflect(-V_world, N_world);
            vec3 envSky = evalOverworldSky(reflDir, sunDir, moonDir, rainStrength, frameTimeCounter, false);
            // Approximate cloud bounce tint in sky IBL
            envSky *= mix(0.05, 1.0, skyFactor);

            // Diamond subtle iridescent dispersion glint at grazing angles!
            vec3 F0 = mix(vec3(f0Scalar), albedo, metallic);
            if (matCode == MAT_CRYSTAL_DIAMOND) {
                float glint = pow(1.0 - max(dot(N_world, V_world), 0.0), 3.0);
                F0 += vec3(0.05, 0.02, 0.08) * glint;
            }

            vec3 F_ibl = F_SchlickRoughness(max(dot(N_world, V_world), 0.0), F0, roughness);
            // Boost mirror sky sheen inside rain puddles so puddles visibly reflect sky, clouds & lights!
            vec3 puddleSheen = mix(F_ibl, max(F_ibl, vec3(0.32 + 0.58 * pow(1.0 - max(dot(N_world, V_world), 0.0), 3.0))), puddleAmount);
            float specFade = mix(1.0 - roughness * 0.85, 1.0, max(metallic * 0.60, puddleAmount * 0.90));
            totalLight += envSky * puddleSheen * specFade * PBR_SPECULAR_INTENSITY * mix(0.30, 1.0, ao);
        }
    #endif

    // =========================================================================
    // 3D VOXEL COLORED BLOCKLIGHT + 1-BOUNCE GI + DUAL-HAND DYNAMIC LIGHTS!
    // =========================================================================
    totalLight += evalBlockLighting(
        voxelLightTexA, feetPos, N_world, flatN_world, cameraPosition,
        albedo, metallic, lmBlock, ao, frameTimeCounter
    );

    if (matCode != MAT_HAND) {
        totalLight += evalDualHandheldLights(
            depthtex0, viewPos, feetPos, N_world, V_world,
            albedo, roughness, metallic, f0Scalar,
            heldItemId, heldBlockLightValue, heldItemId2, heldBlockLightValue2,
            gbufferModelViewInverse, gbufferProjection, gbufferProjectionInverse,
            frameTimeCounter, dither
        );
    }

    // =========================================================================
    // SELF-EMISSION (Torches, Soul Torches, Lava, Glowstone, Sea Lanterns, End Crystals!)
    // =========================================================================
    if (emission > 0.001) {
        vec3 emissiveTint = albedo;
        if (matCode == MAT_LAVA) {
            // Vivid incandescent molten lava (deep volcanic ember crust to blazing orange-gold magma!)
            float lum = luminance(albedo);
            emissiveTint = mix(vec3(0.95, 0.14, 0.01), vec3(1.10, 0.56, 0.08), smoothstep(0.05, 0.45, lum));
        } else if (matCode == MAT_EMISSIVE_SOUL_TORCH || matCode == MAT_EMISSIVE_SOUL_LANTERN || matCode == MAT_EMISSIVE_SOUL_CAMPFIRE) {
            emissiveTint = mix(albedo, vec3(0.22, 0.88, 1.0), 0.45);
        } else if (matCode == MAT_EMISSIVE_TORCH || matCode == MAT_EMISSIVE_LANTERN) {
            emissiveTint = mix(albedo, vec3(1.0, 0.58, 0.16), 0.40);
        } else if (matCode == MAT_EMISSIVE_END_CRYSTAL) {
            emissiveTint = vec3(1.0, 0.35, 1.0);
        }
        totalLight += emissiveTint * emission * 1.30;
    }

    // Night Vision & Darkness / Blindness accessibility support
    if (nightVision > 0.01) {
        totalLight += albedo * 0.28 * nightVision;
    }
    totalLight *= (1.0 - saturate(blindness * 0.85 + darknessFactor * 0.70));

    // =========================================================================
    // PACK SSR REFLECTANCE HINT FOR COMPOSITE PASS (Metals, Crystals & Rain Puddles!)
    // =========================================================================
    float ssrMask = 0.0;
    if (matCode != MAT_HAND && (puddleAmount > 0.02 || metallic > 0.25 || roughness < 0.36)) {
        vec3 F0 = mix(vec3(f0Scalar), albedo, metallic);
        vec3 F = F_SchlickRoughness(max(dot(N_world, V_world), 0.0), F0, roughness);
        ssrMask = saturate(max(luminance(F), puddleAmount * 0.85) * (1.0 - smoothstep(0.42, 0.62, roughness)));
    }

    vec3 N_view_final = normalize(mat3(gbufferModelView) * N_world);

    outColor          = vec4(max(totalLight, vec3(0.0)), 1.0);
    outOpaqueSnapshot = outColor;
    outSSRHint        = vec4(encodeNormal(N_view_final), roughness, ssrMask);
}

#endif
