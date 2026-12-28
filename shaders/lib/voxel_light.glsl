#ifndef AURELIA_VOXEL_LIGHT_GLSL
#define AURELIA_VOXEL_LIGHT_GLSL

#include "/lib/common.glsl"

// =============================================================================
// Aurelia Shaders - 3D Voxel Colored Light Propagation & 1-Bounce GI
// Grid: 96 x 64 x 96 centered on floor(cameraPosition)
// =============================================================================

// Voxel class encoding (HIGH 8 bits of R32UI voxelBlockImg so imageAtomicMax prioritizes Emissive > Translucent > Opaque > Air!):
//   0      = Air
//   1      = Opaque solid (blocks light, reflects 1-bounce GI albedo)
//   2      = Translucent tinted (stained glass / ice / water - transmits & tints light)
//   16..45 = Emissive light sources (emits physical RGB radiance!)

uint packVoxelEntry(uint vClass, vec3 albedoSRGB) {
    uvec3 rgb = uvec3(clamp(albedoSRGB * 255.0, 0.0, 255.0));
    return ((vClass & 0xFFu) << 24u) | ((rgb.r & 0xFFu) << 16u) | ((rgb.g & 0xFFu) << 8u) | (rgb.b & 0xFFu);
}

uint unpackVoxelClass(uint packed) {
    return (packed >> 24u) & 0xFFu;
}

vec3 unpackVoxelAlbedo(uint packed) {
    vec3 srgb = vec3(
        float((packed >> 16u) & 0xFFu),
        float((packed >> 8u)  & 0xFFu),
        float( packed         & 0xFFu)
    ) / 255.0;
    return toLinear(srgb);
}

uint matCodeToVoxelClass(int matCode) {
    if (matCode == MAT_LAVA)                    return 16u;
    if (matCode == MAT_EMISSIVE_TORCH)          return 17u;
    if (matCode == MAT_EMISSIVE_SOUL_TORCH)     return 18u;
    if (matCode == MAT_EMISSIVE_FIRE)           return 19u;
    if (matCode == MAT_EMISSIVE_SOUL_CAMPFIRE)  return 20u;
    if (matCode == MAT_EMISSIVE_GLOWSTONE)      return 21u;
    if (matCode == MAT_EMISSIVE_REDSTONE_LAMP)  return 22u;
    if (matCode == MAT_EMISSIVE_SEA_LANTERN)    return 23u;
    if (matCode == MAT_EMISSIVE_LANTERN)        return 24u;
    if (matCode == MAT_EMISSIVE_SOUL_LANTERN)   return 25u;
    if (matCode == MAT_EMISSIVE_END_ROD)        return 26u;
    if (matCode == MAT_EMISSIVE_SHROOMLIGHT)    return 27u;
    if (matCode == MAT_EMISSIVE_JACK_O_LANTERN) return 28u;
    if (matCode == MAT_EMISSIVE_REDSTONE)       return 29u;
    if (matCode == MAT_EMISSIVE_MAGMA)          return 30u;
    if (matCode == MAT_EMISSIVE_CRYING_OBS)     return 31u;
    if (matCode == MAT_EMISSIVE_FROG_OCHRE)     return 32u;
    if (matCode == MAT_EMISSIVE_FROG_VERDANT)   return 33u;
    if (matCode == MAT_EMISSIVE_FROG_PEARL)     return 34u;
    if (matCode == MAT_EMISSIVE_BEACON)         return 35u;
    if (matCode == MAT_EMISSIVE_AMETHYST_BUD)   return 36u;
    if (matCode == MAT_EMISSIVE_COPPER_BULB)    return 37u;
    if (matCode == MAT_EMISSIVE_WARM_SELECTIVE) return 38u;
    if (matCode == MAT_EMISSIVE_ARCANE_SCULK)   return 39u;
    if (matCode == MAT_PORTAL)                  return 40u;
    if (matCode == MAT_EMISSIVE_END_CRYSTAL)    return 41u;
    if (matCode == MAT_EMISSIVE_FIRE_ENTITY)    return 42u;
    if (matCode == MAT_EMISSIVE_GLOW_ENTITY)    return 43u;

    if (matCode == MAT_GLASS_CLEAR || matCode == MAT_GLASS_STAINED || matCode == MAT_ICE || matCode == MAT_WATER) {
        return 2u;
    }
    if (isFoliageMat(matCode)) {
        return 0u; // Foliage does not block voxel floodfill completely
    }
    return 1u; // Solid opaque blocker
}

// Physically-characterized emission radiance (RGB * intensity) per light source!
vec3 getVoxelEmissionColor(uint vClass, float timeSec) {
    float flicker = 0.94 + 0.06 * sin(timeSec * 7.3) * cos(timeSec * 4.1);
    if (vClass == 16u) return vec3(1.00, 0.34, 0.05) * 6.5;              // Lava (intense molten orange-red)
    if (vClass == 17u) return vec3(1.00, 0.54, 0.16) * 4.4 * flicker;    // Torch (warm amber)
    if (vClass == 18u) return vec3(0.20, 0.85, 1.00) * 3.8 * flicker;    // Soul Torch (ice-cyan)
    if (vClass == 19u) return vec3(1.00, 0.44, 0.10) * 5.2 * flicker;    // Fire / Campfire
    if (vClass == 20u) return vec3(0.18, 0.82, 1.00) * 4.6 * flicker;    // Soul Campfire
    if (vClass == 21u) return vec3(1.00, 0.78, 0.34) * 5.2;              // Glowstone (radiant warm gold)
    if (vClass == 22u) return vec3(1.00, 0.64, 0.25) * 4.8;              // Redstone Lamp (tungsten warm)
    if (vClass == 23u) return vec3(0.55, 0.95, 1.00) * 5.0;              // Sea Lantern (aquamarine cyan)
    if (vClass == 24u) return vec3(1.00, 0.66, 0.24) * 4.8 * flicker;    // Lantern
    if (vClass == 25u) return vec3(0.24, 0.88, 1.00) * 4.2 * flicker;    // Soul Lantern
    if (vClass == 26u) return vec3(0.94, 0.86, 1.00) * 4.6;              // End Rod (pearlescent lavender-white)
    if (vClass == 27u) return vec3(1.00, 0.56, 0.20) * 4.8;              // Shroomlight
    if (vClass == 28u) return vec3(1.00, 0.58, 0.16) * 4.5;              // Jack o'Lantern
    if (vClass == 29u) return vec3(1.00, 0.12, 0.08) * 2.4;              // Redstone Torch / Ore (crimson)
    if (vClass == 30u) return vec3(1.00, 0.30, 0.04) * 2.2;              // Magma Block
    if (vClass == 31u) return vec3(0.62, 0.22, 1.00) * 3.4;              // Crying Obsidian / Respawn Anchor
    if (vClass == 32u) return vec3(1.00, 0.86, 0.56) * 4.8;              // Ochre Froglight
    if (vClass == 33u) return vec3(0.42, 1.00, 0.62) * 4.8;              // Verdant Froglight
    if (vClass == 34u) return vec3(0.96, 0.62, 1.00) * 4.8;              // Pearlescent Froglight
    if (vClass == 35u) return vec3(0.68, 0.96, 1.00) * 6.0;              // Beacon / Conduit
    if (vClass == 36u) return vec3(0.76, 0.38, 1.00) * 2.2;              // Amethyst Cluster
    if (vClass == 37u) return vec3(1.00, 0.62, 0.28) * 4.2;              // Lit Copper Bulb
    if (vClass == 38u) return vec3(1.00, 0.58, 0.22) * 3.0 * flicker;    // Furnace / Candle / Firefly
    if (vClass == 39u) return vec3(0.16, 0.86, 0.82) * 3.4;              // End Portal / Sculk
    if (vClass == 40u) return vec3(0.72, 0.18, 1.00) * 4.6;              // Nether Portal (arcane purple)
    if (vClass == 41u) return vec3(0.92, 0.32, 1.00) * 6.5;              // End Crystal (vivid magenta-violet!)
    if (vClass == 42u) return vec3(1.00, 0.45, 0.10) * 4.5;              // Blaze / Fireball
    if (vClass == 43u) return vec3(0.32, 0.94, 0.92) * 3.2;              // Glow Squid / Allay
    return vec3(0.0);
}

ivec3 feetToVoxelCoord(vec3 feetPos, vec3 camPos) {
    vec3 worldPos = feetPos + camPos;
    ivec3 camVoxel = ivec3(floor(camPos));
    return ivec3(floor(worldPos)) - camVoxel + ivec3(VOXEL_HALF_XZ, VOXEL_HALF_Y, VOXEL_HALF_XZ);
}

bool isInsideVoxelGrid(ivec3 v) {
    return all(greaterThanEqual(v, ivec3(0))) &&
           all(lessThan(v, ivec3(VOXEL_SIZE_XZ, VOXEL_SIZE_Y, VOXEL_SIZE_XZ)));
}

// Convert feetPos to normalized 3D texture UV for smooth hardware trilinear sampling!
vec3 feetToVoxelUV(vec3 feetPos, vec3 camPos) {
    vec3 worldPos = feetPos + camPos;
    vec3 camVoxel = floor(camPos);
    vec3 rel = worldPos - camVoxel + vec3(float(VOXEL_HALF_XZ), float(VOXEL_HALF_Y), float(VOXEL_HALF_XZ));
    return rel / vec3(float(VOXEL_SIZE_XZ), float(VOXEL_SIZE_Y), float(VOXEL_SIZE_XZ));
}

float voxelEdgeFade(vec3 uv) {
    vec3 d = min(uv, 1.0 - uv);
    float m = min(d.x, min(d.y, d.z));
    return smoothstep(0.02, 0.12, m);
}

// --- Handheld Dynamic Light Color & Intensity by Item ID ---
struct HandheldLight {
    vec3  color;
    float radius;
    float intensity;
};

HandheldLight getHandheldLight(int itemId, int vanillaLightLevel, float timeSec) {
    HandheldLight hl;
    hl.color = vec3(1.0, 0.56, 0.20);
    hl.radius = 0.0;
    hl.intensity = 0.0;

    float flicker = 0.95 + 0.05 * sin(timeSec * 8.1 + 1.3) * cos(timeSec * 4.7);

    if (itemId == 11001) { // Torch
        hl.color = vec3(1.00, 0.54, 0.17); hl.radius = 16.0; hl.intensity = 4.2 * flicker;
    } else if (itemId == 11002) { // Soul Torch
        hl.color = vec3(0.20, 0.85, 1.00); hl.radius = 14.0; hl.intensity = 3.8 * flicker;
    } else if (itemId == 11003) { // Lantern
        hl.color = vec3(1.00, 0.68, 0.26); hl.radius = 18.0; hl.intensity = 4.8 * flicker;
    } else if (itemId == 11004) { // Soul Lantern
        hl.color = vec3(0.24, 0.88, 1.00); hl.radius = 15.0; hl.intensity = 4.0 * flicker;
    } else if (itemId == 11005) { // Glowstone
        hl.color = vec3(1.00, 0.78, 0.34); hl.radius = 18.0; hl.intensity = 4.8;
    } else if (itemId == 11006) { // Sea Lantern / Conduit / Glow Berries
        hl.color = vec3(0.54, 0.95, 1.00); hl.radius = 17.0; hl.intensity = 4.5;
    } else if (itemId == 11007) { // Lava Bucket / Blaze Rod / Magma
        hl.color = vec3(1.00, 0.36, 0.06); hl.radius = 19.0; hl.intensity = 5.4 * flicker;
    } else if (itemId == 11008) { // Redstone Torch
        hl.color = vec3(1.00, 0.14, 0.10); hl.radius = 11.0; hl.intensity = 2.6;
    } else if (itemId == 11009) { // End Rod / Beacon / Nether Star
        hl.color = vec3(0.94, 0.86, 1.00); hl.radius = 17.0; hl.intensity = 4.6;
    } else if (itemId == 11010) { // End Crystal / Amethyst / Crying Obsidian
        hl.color = vec3(0.88, 0.32, 1.00); hl.radius = 16.0; hl.intensity = 4.4;
    } else if (itemId == 11011) { // Shroomlight / Campfire / Jack o'Lantern / Copper Bulb
        hl.color = vec3(1.00, 0.58, 0.20); hl.radius = 17.0; hl.intensity = 4.6 * flicker;
    } else if (itemId == 11012) { // Verdant Froglight / Soul Campfire
        hl.color = vec3(0.42, 1.00, 0.64); hl.radius = 16.0; hl.intensity = 4.2;
    } else if (itemId == 11013) { // Pearlescent Froglight
        hl.color = vec3(0.96, 0.64, 1.00); hl.radius = 16.0; hl.intensity = 4.2;
    } else if (vanillaLightLevel > 0) {
        // Fallback for any other vanilla/modded light-emitting item!
        float f = float(vanillaLightLevel) / 15.0;
        hl.color = vec3(1.00, 0.62, 0.26);
        hl.radius = mix(8.0, 17.0, f);
        hl.intensity = mix(1.5, 4.4, f);
    }

    return hl;
}

#endif
