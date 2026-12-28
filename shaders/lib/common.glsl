#ifndef AURELIA_COMMON_GLSL
#define AURELIA_COMMON_GLSL

#include "/lib/settings.glsl"

// =============================================================================
// Aurelia Shaders - Core Math, Noise, Space Transforms & Encoding Utilities
// =============================================================================

const float PI      = 3.14159265359;
const float HALF_PI = 1.57079632679;
const float TAU     = 6.28318530718;
const float INV_PI  = 0.31830988618;
const float EPS     = 1e-5;

// --- Compact Material Codes (0..255, stored in colortex2.b as code/255.0) ---
#define MAT_DEFAULT           0
#define MAT_WATER             1
#define MAT_LAVA              2
#define MAT_GLASS_CLEAR       3
#define MAT_GLASS_STAINED     4
#define MAT_ICE               5
#define MAT_PORTAL            6
#define MAT_SLIME_HONEY       7

#define MAT_PLANT_SHORT      10
#define MAT_PLANT_TALL       11
#define MAT_LEAVES           12
#define MAT_VINES            13
#define MAT_WATER_PLANT      14
#define MAT_LILY_PAD         15

#define MAT_EMISSIVE_TORCH          20
#define MAT_EMISSIVE_SOUL_TORCH     21
#define MAT_EMISSIVE_FIRE           22
#define MAT_EMISSIVE_SOUL_CAMPFIRE  23
#define MAT_EMISSIVE_GLOWSTONE      24
#define MAT_EMISSIVE_REDSTONE_LAMP  25
#define MAT_EMISSIVE_SEA_LANTERN    26
#define MAT_EMISSIVE_LANTERN        27
#define MAT_EMISSIVE_SOUL_LANTERN   28
#define MAT_EMISSIVE_END_ROD        29
#define MAT_EMISSIVE_SHROOMLIGHT    30
#define MAT_EMISSIVE_JACK_O_LANTERN 31
#define MAT_EMISSIVE_REDSTONE       32
#define MAT_EMISSIVE_MAGMA          33
#define MAT_EMISSIVE_CRYING_OBS     34
#define MAT_EMISSIVE_FROG_OCHRE     35
#define MAT_EMISSIVE_FROG_VERDANT   36
#define MAT_EMISSIVE_FROG_PEARL     37
#define MAT_EMISSIVE_BEACON         38
#define MAT_EMISSIVE_AMETHYST_BUD   39
#define MAT_EMISSIVE_COPPER_BULB    40
#define MAT_EMISSIVE_WARM_SELECTIVE 41
#define MAT_EMISSIVE_ARCANE_SCULK   42
#define MAT_EMISSIVE_END_CRYSTAL    43
#define MAT_EMISSIVE_FIRE_ENTITY    44
#define MAT_EMISSIVE_GLOW_ENTITY    45

#define MAT_METAL_IRON        50
#define MAT_METAL_GOLD        51
#define MAT_METAL_COPPER      52
#define MAT_METAL_COPPER_EXP  53
#define MAT_METAL_COPPER_OXI  54
#define MAT_METAL_NETHERITE   55
#define MAT_CRYSTAL_DIAMOND   56
#define MAT_CRYSTAL_EMERALD   57
#define MAT_CRYSTAL_MINERAL   58
#define MAT_ORE_MINERAL       59
#define MAT_POLISHED_STONE    60
#define MAT_WOOD              61
#define MAT_ROUGH_STONE       62
#define MAT_SOIL_ORGANIC      63
#define MAT_SNOW              64
#define MAT_HAND              70
#define MAT_ENTITY            71

int blockIdToMatCode(int id) {
    if (id == 10001) return MAT_WATER;
    if (id == 10002) return MAT_LAVA;
    if (id == 10100) return MAT_GLASS_CLEAR;
    if (id == 10101) return MAT_GLASS_STAINED;
    if (id == 10102) return MAT_ICE;
    if (id == 10103) return MAT_PORTAL;
    if (id == 10104) return MAT_SLIME_HONEY;

    if (id >= 10200 && id <= 10205) return MAT_PLANT_SHORT + (id - 10200);
    if (id >= 10300 && id <= 10322) return MAT_EMISSIVE_TORCH + (id - 10300);
    if (id >= 10400 && id <= 10414) return MAT_METAL_IRON + (id - 10400);

    if (id == 10500) return MAT_EMISSIVE_END_CRYSTAL;
    if (id == 10501) return MAT_EMISSIVE_FIRE_ENTITY;
    if (id == 10502) return MAT_EMISSIVE_GLOW_ENTITY;

    return MAT_DEFAULT;
}

bool isEmissiveMat(int m) {
    return (m == MAT_LAVA) || (m >= MAT_EMISSIVE_TORCH && m <= MAT_EMISSIVE_GLOW_ENTITY) || (m == MAT_PORTAL);
}

bool isFoliageMat(int m) {
    return (m >= MAT_PLANT_SHORT && m <= MAT_LILY_PAD);
}

// --- Scalar & Vector Helpers ---
float saturate(float x) { return clamp(x, 0.0, 1.0); }
vec2  saturate(vec2 x)  { return clamp(x, 0.0, 1.0); }
vec3  saturate(vec3 x)  { return clamp(x, 0.0, 1.0); }
vec4  saturate(vec4 x)  { return clamp(x, 0.0, 1.0); }

float sqr(float x) { return x * x; }
vec3  sqr(vec3 x)  { return x * x; }

float luminance(vec3 c) {
    return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

vec3 toLinear(vec3 srgb) {
    return pow(max(srgb, vec3(0.0)), vec3(2.2));
}

vec3 toSRGB(vec3 lin) {
    return pow(max(lin, vec3(0.0)), vec3(1.0 / 2.2));
}

float linearStep(float edge0, float edge1, float x) {
    return saturate((x - edge0) / max(edge1 - edge0, EPS));
}

// --- Octahedral Normal Encoding / Decoding ---
vec2 octSignNotZero(vec2 v) {
    return vec2((v.x >= 0.0) ? 1.0 : -1.0, (v.y >= 0.0) ? 1.0 : -1.0);
}

vec2 encodeNormal(vec3 n) {
    n = normalize(n);
    vec2 p = n.xy / max(abs(n.x) + abs(n.y) + abs(n.z), EPS);
    if (n.z < 0.0) {
        p = (1.0 - abs(p.yx)) * octSignNotZero(p);
    }
    return p * 0.5 + 0.5;
}

vec3 decodeNormal(vec2 e) {
    vec2 f = e * 2.0 - 1.0;
    vec3 n = vec3(f.x, f.y, 1.0 - abs(f.x) - abs(f.y));
    float t = saturate(-n.z);
    n.xy += mix(vec2(t), vec2(-t), step(vec2(0.0), n.xy));
    return normalize(n);
}

// --- Dithering & Quasi-Random Noise ---
float interleavedGradientNoise(vec2 pixelCoord) {
    vec3 magic = vec3(0.06711056, 0.00583715, 52.9829189);
    return fract(magic.z * fract(dot(pixelCoord, magic.xy)));
}

float temporalIGN(vec2 pixelCoord, int frame) {
    vec2 offset = vec2(frame % 64) * vec2(5.588238, 5.588238);
    return interleavedGradientNoise(pixelCoord + offset);
}

// --- Fast Procedural Hash & Noise ---
float hash12(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

vec2 hash22(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.xx + p3.yz) * p3.zy);
}

float hash13(vec3 p3) {
    p3 = fract(p3 * 0.1031);
    p3 += dot(p3, p3.zyx + 31.32);
    return fract((p3.x + p3.y) * p3.z);
}

float valueNoise2D(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    float a = hash12(i + vec2(0.0, 0.0));
    float b = hash12(i + vec2(1.0, 0.0));
    float c = hash12(i + vec2(0.0, 1.0));
    float d = hash12(i + vec2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float valueNoise3D(vec3 p) {
    vec3 i = floor(p);
    vec3 f = fract(p);
    vec3 u = f * f * (3.0 - 2.0 * f);

    float n000 = hash13(i + vec3(0.0, 0.0, 0.0));
    float n100 = hash13(i + vec3(1.0, 0.0, 0.0));
    float n010 = hash13(i + vec3(0.0, 1.0, 0.0));
    float n110 = hash13(i + vec3(1.0, 1.0, 0.0));
    float n001 = hash13(i + vec3(0.0, 0.0, 1.0));
    float n101 = hash13(i + vec3(1.0, 0.0, 1.0));
    float n011 = hash13(i + vec3(0.0, 1.0, 1.0));
    float n111 = hash13(i + vec3(1.0, 1.0, 1.0));

    float nx00 = mix(n000, n100, u.x);
    float nx10 = mix(n010, n110, u.x);
    float nx01 = mix(n001, n101, u.x);
    float nx11 = mix(n011, n111, u.x);
    float nxy0 = mix(nx00, nx10, u.y);
    float nxy1 = mix(nx01, nx11, u.y);
    return mix(nxy0, nxy1, u.z);
}

float fbm2D(vec2 p, int octaves) {
    float val = 0.0;
    float amp = 0.5;
    mat2 rot = mat2(0.80, 0.60, -0.60, 0.80);
    for (int i = 0; i < octaves; i++) {
        val += amp * valueNoise2D(p);
        p = rot * p * 2.03 + vec2(17.1, 31.7);
        amp *= 0.5;
    }
    return val;
}

float fbm3D(vec3 p, int octaves) {
    float val = 0.0;
    float amp = 0.5;
    for (int i = 0; i < octaves; i++) {
        val += amp * valueNoise3D(p);
        p = p * 2.02 + vec3(13.7, 29.3, 41.1);
        amp *= 0.5;
    }
    return val;
}

// Smooth Voronoi distance for caustics & puddles
float voronoi2D(vec2 x) {
    vec2 n = floor(x);
    vec2 f = fract(x);
    float md = 8.0;
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            vec2 g = vec2(float(i), float(j));
            vec2 o = hash22(n + g);
            vec2 r = g + o - f;
            float d = dot(r, r);
            md = min(md, d);
        }
    }
    return sqrt(md);
}

// --- Shadow Space Distortion (Sharper Near-Player Shadows) ---
const float SHADOW_DISTORT_BIAS = 0.86;

vec3 distortShadowPos(vec3 shadowClipPos) {
    float dist = length(shadowClipPos.xy);
    float distortFactor = mix(1.0, dist, SHADOW_DISTORT_BIAS);
    shadowClipPos.xy /= distortFactor;
    shadowClipPos.z *= 0.25;
    return shadowClipPos;
}

float getShadowDistortFactor(vec2 shadowClipXY) {
    float dist = length(shadowClipXY);
    return mix(1.0, dist, SHADOW_DISTORT_BIAS);
}

// --- Halton Sequence for Sub-Pixel TAA Jitter ---
vec2 getTAAJitter(int frame, float width, float height) {
    const vec2 halton8[8] = vec2[8](
        vec2(0.500000, 0.333333),
        vec2(0.250000, 0.666667),
        vec2(0.750000, 0.111111),
        vec2(0.125000, 0.444444),
        vec2(0.625000, 0.777778),
        vec2(0.375000, 0.222222),
        vec2(0.875000, 0.555556),
        vec2(0.062500, 0.888889)
    );
    vec2 h = halton8[frame & 7] - 0.5;
    return (h * 2.0) / vec2(width, height);
}

// --- Screen / View / Feet Space Transforms ---
vec3 screenToView(vec3 screenPos, mat4 projInv) {
    vec4 ndc = vec4(screenPos * 2.0 - 1.0, 1.0);
    vec4 view = projInv * ndc;
    return view.xyz / view.w;
}

vec3 viewToScreen(vec3 viewPos, mat4 proj) {
    vec4 clip = proj * vec4(viewPos, 1.0);
    return (clip.xyz / clip.w) * 0.5 + 0.5;
}

vec3 viewToFeet(vec3 viewPos, mat4 mvInv) {
    return (mvInv * vec4(viewPos, 1.0)).xyz;
}

vec3 feetToView(vec3 feetPos, mat4 mv) {
    return (mv * vec4(feetPos, 1.0)).xyz;
}

vec3 viewDirToWorld(vec3 viewDir, mat4 mvInv) {
    return normalize(mat3(mvInv) * viewDir);
}

#endif
