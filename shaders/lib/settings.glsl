#ifndef AURELIA_SETTINGS_GLSL
#define AURELIA_SETTINGS_GLSL

// =============================================================================
// Aurelia Shaders v1.0.0 - Configurable Options (Parsed by Iris Option Menu)
// =============================================================================

// --- Lighting & Shadows ---
#define SHADOW_QUALITY 1 // [0 1 2 3]
#define AO_QUALITY 1 // [0 1 2 3]
#define VOXEL_GI_QUALITY 1 // [0 1 2]
#define HANDHELD_LIGHT_ENABLED 1 // [0 1]
#define SHADOW_SOFTNESS 1.0 // [0.4 0.7 1.0 1.3 1.6]
#define GI_BOUNCE_STRENGTH 1.0 // [0.0 0.5 1.0 1.5 2.0]
#define BLOCKLIGHT_INTENSITY 1.0 // [0.6 0.8 1.0 1.25 1.5]

// --- Water & Underwater ---
#define WATER_WAVES_ENABLED 1 // [0 1]
#define CAUSTICS_ENABLED 1 // [0 1]
#define SSR_QUALITY 1 // [0 1 2 3]
#define WATER_CLARITY 1.0 // [0.5 0.75 1.0 1.35 1.75]
#define WATER_REFRACTION_STRENGTH 1.0 // [0.0 0.5 1.0 1.5]
#define UNDERWATER_GODRAYS_STRENGTH 1.0 // [0.0 0.5 1.0 1.5 2.0]

// --- Atmosphere, Clouds & Dimensions ---
#define VOLUMETRIC_QUALITY 1 // [0 1 2 3]
#define CLOUD_QUALITY 1 // [0 1 2 3]
#define CLOUD_COVERAGE 0.50 // [0.25 0.38 0.50 0.62 0.75]
#define FOG_DENSITY 1.0 // [0.3 0.6 1.0 1.4 1.8]
#define NETHER_HEAT_DISTORTION 1.0 // [0.0 0.5 1.0 1.5]
#define END_NEBULA_INTENSITY 1.0 // [0.5 0.75 1.0 1.35 1.75]

// --- PBR Materials & Weather ---
#define RAIN_PUDDLES_ENABLED 1 // [0 1]
#define WAVING_FOLIAGE_ENABLED 1 // [0 1]
#define PBR_SPECULAR_INTENSITY 1.0 // [0.5 0.75 1.0 1.25 1.5]
#define PROCEDURAL_NORMAL_STRENGTH 1.0 // [0.0 0.5 1.0 1.5]
#define GLASS_REFLECTION_STRENGTH 1.0 // [0.4 0.7 1.0 1.35 1.7]

// --- Post-Processing & Color ---
#define TAA_ENABLED 1 // [0 1]
#define BLOOM_ENABLED 1 // [0 1]
#define BLOOM_STRENGTH 1.0 // [0.3 0.6 1.0 1.4 1.8]
#define TONEMAP_OPERATOR 0 // [0 1]
#define AUTO_EXPOSURE_ENABLED 1 // [0 1]
#define EXPOSURE_BIAS 0.0 // [-1.0 -0.5 -0.25 0.0 0.25 0.5 1.0]
#define SATURATION_BOOST 1.05 // [0.85 0.95 1.0 1.05 1.15 1.25]

// --- Derived Shadow Constants (Read by Iris Shadow Pipeline) ---
#if SHADOW_QUALITY == 0
    const int shadowMapResolution = 1024;
    const float shadowDistance = 96.0;
    #define SHADOW_SAMPLES 4
#elif SHADOW_QUALITY == 1
    const int shadowMapResolution = 2048;
    const float shadowDistance = 128.0;
    #define SHADOW_SAMPLES 9
#elif SHADOW_QUALITY == 2
    const int shadowMapResolution = 2048;
    const float shadowDistance = 160.0;
    #define SHADOW_SAMPLES 16
#else
    const int shadowMapResolution = 4096;
    const float shadowDistance = 200.0;
    #define SHADOW_SAMPLES 24
#endif

const float shadowDistanceRenderMul = 1.0;
const float shadowIntervalSize = 2.0;
const bool generateShadowMipmap = false;
const bool shadowHardwareFiltering = false;
const float sunPathRotation = -32.0;

// --- Voxel Grid Constants ---
#define VOXEL_SIZE_XZ 96
#define VOXEL_SIZE_Y  64
#define VOXEL_HALF_XZ 48
#define VOXEL_HALF_Y  32

#endif
