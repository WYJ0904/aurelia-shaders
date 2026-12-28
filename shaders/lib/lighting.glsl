#ifndef AURELIA_LIGHTING_GLSL
#define AURELIA_LIGHTING_GLSL

#include "/lib/pbr.glsl"
#include "/lib/water.glsl"
#include "/lib/voxel_light.glsl"

// =============================================================================
// Aurelia Shaders - Rain Wetness/Puddles, Handheld Dynamic Lights & Blocklight
// =============================================================================

struct RainWetnessResult {
    vec3  albedo;
    vec3  normalWorld;
    float roughness;
    float f0Scalar;
    float puddleAmount;
    float dampAmount;
};

// Apply physically grounded rain wetness, darkening, puddles & live raindrop ripples!
RainWetnessResult applyRainWetness(
    vec3 albedo,
    vec3 normalWorld,
    vec3 flatNormalWorld,
    float roughness,
    float metallic,
    float f0Scalar,
    float porosity,
    int matCode,
    vec3 worldPos,
    float skyLight,
    float wetness,
    float rainStrength,
    float timeSec
) {
    RainWetnessResult r;
    r.albedo       = albedo;
    r.normalWorld  = normalWorld;
    r.roughness    = roughness;
    r.f0Scalar     = f0Scalar;
    r.puddleAmount = 0.0;
    r.dampAmount   = 0.0;

    #if RAIN_PUDDLES_ENABLED == 0
        return r;
    #endif

    // Only outdoor sky-exposed surfaces get wet (under roofs, overhangs & caves stay dry!)
    float outdoor = smoothstep(0.68, 0.94, skyLight);
    float wet = wetness * outdoor;
    if (wet <= 0.005 || matCode == MAT_SNOW || matCode == MAT_ICE || matCode == MAT_LAVA || isEmissiveMat(matCode)) {
        return r;
    }

    // Damp darkening (porous materials like stone, wood, dirt darken richly when wet!)
    float slopeWet = mix(0.55, 1.0, saturate(flatNormalWorld.y * 0.5 + 0.5));
    float damp = wet * slopeWet;
    r.dampAmount = damp;

    // Porous darkening & subtle wet sheen
    float darken = mix(1.0, 1.0 - 0.48 * porosity, damp);
    r.albedo = albedo * darken;
    r.roughness = mix(roughness, max(roughness * 0.36, 0.11), damp * (1.0 - metallic * 0.55));

    // Puddle formation on flat upward-facing ground (stone, cobble, bricks, polished stone, dirt/grass)
    // Wood, foliage & wool resist deep mirror puddles naturally
    float matPuddleScale = 1.0;
    if (matCode == MAT_WOOD) matPuddleScale = 0.25;
    else if (isFoliageMat(matCode)) matPuddleScale = 0.0;
    else if (matCode == MAT_SOIL_ORGANIC) matPuddleScale = 0.62;
    else if (matCode == MAT_METAL_IRON || matCode == MAT_METAL_GOLD || matCode == MAT_METAL_COPPER || matCode == MAT_METAL_NETHERITE) matPuddleScale = 0.40;

    float upFace = smoothstep(0.82, 0.96, flatNormalWorld.y);
    if (upFace > 0.01 && matPuddleScale > 0.01) {
        // Multi-scale organic puddle pools that grow visibly across stone/cobble/paths during rain and dry cleanly!
        float nLarge = fbm2D(worldPos.xz * 0.24, 3);
        float nFine  = valueNoise2D(worldPos.xz * 0.85);
        float poolField = nLarge * 0.74 + nFine * 0.26;

        // Smooth threshold: 0 wetness -> dry, 0.5 -> scattered pools, 1.0 -> rich ~60% reflective puddles!
        float thresh = mix(0.84, 0.34, wet);
        float puddle = smoothstep(thresh, thresh + 0.08, poolField) * upFace * matPuddleScale * smoothstep(0.05, 0.28, wet);
        r.puddleAmount = puddle;

        if (puddle > 0.005) {
            // Smooth water film with crisp expanding raindrop ripples while raining!
            float eps = 0.045;
            float rC = evalRainRipples(worldPos.xz, timeSec, rainStrength * outdoor);
            float rX = evalRainRipples(worldPos.xz + vec2(eps, 0.0), timeSec, rainStrength * outdoor);
            float rZ = evalRainRipples(worldPos.xz + vec2(0.0, eps), timeSec, rainStrength * outdoor);
            vec3 puddleN = normalize(vec3((rC - rX) / eps * 2.6, 1.0, (rC - rZ) / eps * 2.6));

            r.normalWorld = normalize(mix(normalWorld, puddleN, puddle));
            r.roughness   = mix(r.roughness, 0.02, puddle);
            r.f0Scalar    = mix(r.f0Scalar, 0.045, puddle);
            r.albedo      = mix(r.albedo, r.albedo * 0.58, puddle);
        }
    }

    return r;
}

// Fast 6-step screen-space occlusion check from surface toward player hand light
float evalHandheldOcclusion(
    sampler2D depthTex,
    vec3 surfViewPos,
    vec3 lightViewPos,
    mat4 proj,
    mat4 projInv,
    float dither
) {
    vec3 delta = lightViewPos - surfViewPos;
    float dist = length(delta);
    if (dist < 0.75 || dist > 20.0) return 1.0;

    float vis = 1.0;
    for (int i = 1; i <= 5; i++) {
        float t = (float(i) - 0.5 + dither * 0.5) / 6.0;
        vec3 p = mix(surfViewPos, lightViewPos, t);
        if (p.z > -0.15) continue;
        vec3 sp = viewToScreen(p, proj);
        if (any(lessThan(sp.xy, vec2(0.0))) || any(greaterThan(sp.xy, vec2(1.0)))) continue;
        float sd = texture(depthTex, sp.xy).r;
        vec3 sv = screenToView(vec3(sp.xy, sd), projInv);
        // If geometry sits significantly closer to camera than the ray sample, occlude softly
        float occ = sv.z - p.z;
        if (occ > 0.25 && occ < 3.5) {
            vis *= 0.55;
        }
    }
    return vis;
}

// Evaluate dual-hand (Main Hand + Off Hand) physical point lighting!
vec3 evalDualHandheldLights(
    sampler2D depthTex,
    vec3 viewPos,
    vec3 feetPos,
    vec3 N_world,
    vec3 V_world,
    vec3 albedo,
    float roughness,
    float metallic,
    float f0Scalar,
    int mainItemId,
    int mainLightLvl,
    int offItemId,
    int offLightLvl,
    mat4 mvInv,
    mat4 proj,
    mat4 projInv,
    float timeSec,
    float dither
) {
    #if HANDHELD_LIGHT_ENABLED == 0
        return vec3(0.0);
    #endif

    vec3 total = vec3(0.0);

    // Main hand (right side) & Off hand (left side)
    for (int h = 0; h < 2; h++) {
        int id  = (h == 0) ? mainItemId  : offItemId;
        int lvl = (h == 0) ? mainLightLvl : offLightLvl;
        HandheldLight hl = getHandheldLight(id, lvl, timeSec);
        if (hl.intensity <= 0.001 || hl.radius <= 0.1) continue;

        // Place point light slightly in front & to the right/left of player camera (actual hand position)
        vec3 handOffsetView = vec3((h == 0) ? 0.32 : -0.32, -0.22, -0.35);
        vec3 handFeet = (mvInv * vec4(handOffsetView, 1.0)).xyz;

        vec3 toLight = handFeet - feetPos;
        float dist = length(toLight);
        if (dist > hl.radius) continue;

        vec3 L = toLight / max(dist, 1e-4);
        // Smooth physical inverse-square attenuation with zero harsh cutoff at radius edge
        float rNorm = saturate(1.0 - dist / hl.radius);
        float atten = (rNorm * rNorm) / (1.0 + 0.18 * dist * dist);

        // Subtle wrap lighting for close-up held torches so adjacent tunnel walls feel warm & enveloping
        float occ = evalHandheldOcclusion(depthTex, viewPos, handOffsetView, proj, projInv, dither);
        vec3 brdf = evalDirectPBR(N_world, V_world, L, albedo, roughness, metallic, f0Scalar);

        // Soft bounce fill right next to torch so angled corners don't clip abruptly
        float wrapNoL = saturate(dot(N_world, L) * 0.65 + 0.35);
        vec3 bounceFill = albedo * INV_PI * (1.0 - metallic) * wrapNoL * 0.14;

        total += (brdf + bounceFill) * hl.color * hl.intensity * atten * occ;
    }

    return total;
}

// Compute physically natural blocklight (combining 3D Voxel Colored Flood-Fill + Vanilla Occluded Lightmap!)
vec3 evalBlockLighting(
    sampler3D voxelTex,
    vec3 feetPos,
    vec3 worldNormal,
    vec3 flatNormalWorld,
    vec3 camPos,
    vec3 albedo,
    float metallic,
    float lmBlock,
    float ao,
    float timeSec
) {
    // Vanilla occluded blocklight curve (smooth inverse-square feel, zero flat glow)
    float vanillaCurve = pow(saturate(lmBlock), 2.45) * 1.85 + pow(saturate(lmBlock), 5.0) * 1.45;
    vec3 vanillaTint = vec3(1.00, 0.62, 0.28);
    vec3 fallbackLight = vanillaTint * vanillaCurve * BLOCKLIGHT_INTENSITY;

    #if VOXEL_GI_QUALITY == 0
        return albedo * INV_PI * (1.0 - metallic * 0.7) * fallbackLight * mix(0.45, 1.0, ao);
    #else
        // Sample 3D voxel light volume nudged out along geometric normal so solid blocks read adjacent air light!
        vec3 sampleFeet = feetPos + flatNormalWorld * 0.65;
        vec3 uv = feetToVoxelUV(sampleFeet, camPos);
        float fade = voxelEdgeFade(uv);

        vec3 voxelRadiance = vec3(0.0);
        if (fade > 0.001) {
            vec4 vSamp = texture(voxelTex, uv);
            voxelRadiance = max(vSamp.rgb, vec3(0.0));
        }

        // Blend voxel colored light seamlessly with vanilla lightmap:
        // - Inside voxel grid: voxel light provides true RGB color (blue soul torches, cyan sea lanterns, orange lava, violet end crystals!)
        //   AND 1-bounce GI tint!
        // - If voxel volume is still warming up or a block wasn't voxelized (e.g., far away), smoothly preserve vanilla occluded light!
        float voxelLum = luminance(voxelRadiance);
        vec3 coloredBlockLight = voxelRadiance * 1.25 * BLOCKLIGHT_INTENSITY;

        // Ensure blocks with vanilla blocklight outside voxel range (or freshly placed in frame 1) never go unexpectedly dark
        float fallbackBlend = saturate(1.0 - fade * smoothstep(0.01, 0.14, voxelLum));
        vec3 finalBlockLight = mix(coloredBlockLight, max(coloredBlockLight, fallbackLight), fallbackBlend * 0.85);

        // Apply subtle directional relief from perturbed vs flat normal
        float microRelief = 0.85 + 0.15 * saturate(dot(worldNormal, flatNormalWorld));
        return albedo * INV_PI * (1.0 - metallic * 0.65) * finalBlockLight * microRelief * mix(0.40, 1.0, ao);
    #endif
}

#endif
