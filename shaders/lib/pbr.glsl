#ifndef AURELIA_PBR_GLSL
#define AURELIA_PBR_GLSL

#include "/lib/common.glsl"

// =============================================================================
// Aurelia Shaders - Physically Based Rendering (Cook-Torrance GGX + Vanilla PBR)
// =============================================================================

struct PBRMaterial {
    vec3  albedo;
    float roughness;
    float metallic;
    float emission;
    float f0Scalar;
    float porosity;     // How strongly rain darkens & absorbs vs puddles
    float sss;          // Subsurface scattering factor
};

// --- GGX Normal Distribution Function ---
float D_GGX(float NoH, float alpha) {
    float a2 = alpha * alpha;
    float denom = NoH * NoH * (a2 - 1.0) + 1.0;
    return a2 / max(PI * denom * denom, 1e-6);
}

// --- Height-Correlated Smith-GGX Visibility ---
float V_SmithGGXCorrelated(float NoV, float NoL, float alpha) {
    float a2 = alpha * alpha;
    float ggxV = NoL * sqrt(NoV * NoV * (1.0 - a2) + a2);
    float ggxL = NoV * sqrt(NoL * NoL * (1.0 - a2) + a2);
    return 0.5 / max(ggxV + ggxL, 1e-5);
}

// --- Schlick Fresnel ---
vec3 F_Schlick(float VoH, vec3 F0) {
    float f = pow(saturate(1.0 - VoH), 5.0);
    return F0 + (1.0 - F0) * f;
}

vec3 F_SchlickRoughness(float NoV, vec3 F0, float roughness) {
    float f = pow(saturate(1.0 - NoV), 5.0);
    return F0 + (max(vec3(1.0 - roughness), F0) - F0) * f;
}

// --- Full Direct Cook-Torrance PBR Evaluation (with Multi-Scatter Energy Compensation) ---
vec3 evalDirectPBR(vec3 N, vec3 V, vec3 L, vec3 albedo, float roughness, float metallic, float f0Scalar) {
    float NoL = saturate(dot(N, L));
    if (NoL <= 0.0) return vec3(0.0);

    float NoV = max(dot(N, V), 1e-4);
    vec3 H = normalize(V + L);
    float NoH = saturate(dot(N, H));
    float VoH = saturate(dot(V, H));

    float r = clamp(roughness, 0.045, 1.0);
    float alpha = r * r;

    vec3 F0 = mix(vec3(f0Scalar), albedo, metallic);

    float D = D_GGX(NoH, alpha);
    float G = V_SmithGGXCorrelated(NoV, NoL, alpha);
    vec3  F = F_Schlick(VoH, F0);

    vec3 specular = (D * G) * F * PBR_SPECULAR_INTENSITY;

    // Subtle multi-scattering compensation for rough metals so iron/netherite/gold stay luminous
    vec3 multiScatter = F0 * (0.28 * metallic * r);
    specular += multiScatter * (NoL * INV_PI);

    vec3 kD = (vec3(1.0) - F) * (1.0 - metallic);
    // Burley-inspired energy-preserving diffuse
    float fd90 = 0.5 + 2.0 * VoH * VoH * r;
    float lightScatter = 1.0 + (fd90 - 1.0) * pow(1.0 - NoL, 5.0);
    float viewScatter  = 1.0 + (fd90 - 1.0) * pow(1.0 - NoV, 5.0);
    vec3 diffuse = kD * albedo * INV_PI * mix(1.0, lightScatter * viewScatter, 0.45);

    return (diffuse + specular) * NoL;
}

// --- Derive Physically Distinct Material Properties from Vanilla Textures + Block ID ---
PBRMaterial deriveVanillaPBR(vec3 albedoLin, int matCode, vec3 worldPos) {
    PBRMaterial m;
    m.albedo    = albedoLin;
    m.roughness = 0.80;
    m.metallic  = 0.0;
    m.emission  = 0.0;
    m.f0Scalar  = 0.04;
    m.porosity  = 0.45;
    m.sss       = 0.0;

    float lum = luminance(albedoLin);
    float maxC = max(albedoLin.r, max(albedoLin.g, albedoLin.b));
    float minC = min(albedoLin.r, min(albedoLin.g, albedoLin.b));
    float sat = (maxC > 1e-4) ? (maxC - minC) / maxC : 0.0;

    // Subtle micro-variation from texture brightness so beveled block edges look machined/natural
    float detailVar = clamp((lum - 0.35) * 0.25, -0.10, 0.10);

    if (matCode == MAT_METAL_IRON) {
        m.metallic  = 0.92;
        m.roughness = clamp(0.24 - detailVar * 0.7, 0.14, 0.38);
        m.f0Scalar  = 0.04;
        m.porosity  = 0.05;
    } else if (matCode == MAT_METAL_GOLD) {
        m.metallic  = 0.98;
        m.roughness = clamp(0.15 - detailVar * 0.5, 0.08, 0.28);
        m.f0Scalar  = 0.04;
        m.porosity  = 0.02;
    } else if (matCode == MAT_METAL_COPPER) {
        m.metallic  = 0.95;
        m.roughness = clamp(0.21 - detailVar * 0.6, 0.12, 0.34);
        m.f0Scalar  = 0.04;
        m.porosity  = 0.05;
    } else if (matCode == MAT_METAL_COPPER_EXP) {
        // Detect turquoise oxidation patina pixels vs exposed bare copper pixels!
        float patinaMask = smoothstep(0.02, 0.14, albedoLin.g - albedoLin.r * 0.85);
        m.metallic  = mix(0.90, 0.18, patinaMask);
        m.roughness = mix(0.26, 0.68, patinaMask);
        m.porosity  = mix(0.10, 0.55, patinaMask);
    } else if (matCode == MAT_METAL_COPPER_OXI) {
        m.metallic  = 0.20;
        m.roughness = clamp(0.64 - detailVar * 0.4, 0.50, 0.78);
        m.porosity  = 0.55;
    } else if (matCode == MAT_METAL_NETHERITE) {
        // Heavy dark brushed alloy with sleek metallic gunmetal specular (never washed out or blue!)
        m.metallic  = 0.82;
        m.roughness = clamp(0.30 - detailVar * 0.6, 0.22, 0.42);
        m.f0Scalar  = 0.04;
        m.porosity  = 0.08;
    } else if (matCode == MAT_CRYSTAL_DIAMOND) {
        // High-IOR dielectric crystal (Diamond IOR ~ 2.42 -> F0 ~ 0.17)
        float gemMask = smoothstep(0.15, 0.50, sat) * smoothstep(0.08, 0.26, albedoLin.b);
        m.metallic  = mix(0.0, 0.10, gemMask);
        m.roughness = mix(0.76, 0.06, gemMask);
        m.f0Scalar  = mix(0.04, 0.18, gemMask);
        m.porosity  = mix(0.45, 0.02, gemMask);
        m.sss       = 0.16 * gemMask;
    } else if (matCode == MAT_CRYSTAL_EMERALD) {
        // Faceted green gemstone (Emerald crisp specular + deep brilliance)
        float gemMask = smoothstep(0.16, 0.48, sat) * smoothstep(0.06, 0.20, albedoLin.g);
        m.metallic  = mix(0.0, 0.08, gemMask);
        m.roughness = mix(0.76, 0.08, gemMask);
        m.f0Scalar  = mix(0.04, 0.14, gemMask);
        m.porosity  = mix(0.45, 0.02, gemMask);
        m.sss       = 0.14 * gemMask;
    } else if (matCode == MAT_CRYSTAL_MINERAL) {
        // Amethyst, Quartz, Prismarine
        m.metallic  = 0.04;
        m.roughness = clamp(0.22 - detailVar * 0.5, 0.12, 0.35);
        m.f0Scalar  = 0.08;
        m.porosity  = 0.12;
        m.sss       = 0.08;
    } else if (matCode == MAT_ORE_MINERAL) {
        // Detect ore veins inside stone using saturation/luminance difference
        float veinMask = saturate(smoothstep(0.16, 0.45, sat) + smoothstep(0.45, 0.75, lum) * 0.5);
        m.metallic  = 0.72 * veinMask;
        m.roughness = mix(0.80, 0.24, veinMask);
        m.f0Scalar  = mix(0.04, 0.09, veinMask);
        m.porosity  = mix(0.45, 0.08, veinMask);
    } else if (matCode == MAT_POLISHED_STONE) {
        m.metallic  = 0.0;
        m.roughness = clamp(0.32 - detailVar * 0.5, 0.22, 0.44);
        m.f0Scalar  = 0.055;
        m.porosity  = 0.18;
    } else if (matCode == MAT_WOOD) {
        // Matte warm organic wood grain (NEVER plastic!)
        m.metallic  = 0.0;
        m.roughness = clamp(0.76 - detailVar * 0.3, 0.64, 0.86);
        m.f0Scalar  = 0.032;
        m.porosity  = 0.72;
    } else if (matCode == MAT_ROUGH_STONE) {
        m.metallic  = 0.0;
        m.roughness = clamp(0.80 - detailVar * 0.4, 0.68, 0.90);
        m.f0Scalar  = 0.04;
        m.porosity  = 0.48;
    } else if (matCode == MAT_SOIL_ORGANIC) {
        m.metallic  = 0.0;
        m.roughness = 0.92;
        m.f0Scalar  = 0.028;
        m.porosity  = 0.82;
    } else if (matCode == MAT_SNOW) {
        m.metallic  = 0.0;
        m.roughness = 0.62;
        m.f0Scalar  = 0.038;
        m.porosity  = 0.0; // Snow does not form dark wet puddles
        m.sss       = 0.45;
    } else if (isFoliageMat(matCode)) {
        m.metallic  = 0.0;
        m.roughness = 0.72;
        m.f0Scalar  = 0.035;
        m.porosity  = 0.50;
        m.sss       = 0.65;
    } else if (matCode == MAT_ICE) {
        m.metallic  = 0.0;
        m.roughness = 0.12;
        m.f0Scalar  = 0.035;
        m.porosity  = 0.0;
        m.sss       = 0.50;
    } else if (matCode == MAT_GLASS_CLEAR || matCode == MAT_GLASS_STAINED) {
        m.metallic  = 0.0;
        m.roughness = 0.04;
        m.f0Scalar  = 0.05;
        m.porosity  = 0.0;
    } else if (matCode == MAT_LAVA) {
        m.roughness = 0.42;
        // Rich incandescent molten magma (keeps deep fiery orange-red contrast, never bleached white!)
        float molten = smoothstep(0.05, 0.45, lum);
        m.emission  = mix(0.75, 2.35, molten);
    } else if (matCode == MAT_PORTAL) {
        m.roughness = 0.20;
        m.emission  = 2.6;
    } else if (isEmissiveMat(matCode)) {
        // Selective pixel emission: dark structural frames (wood/iron on lanterns, rock on magma/amethyst) don't glow!
        if (matCode == MAT_EMISSIVE_TORCH || matCode == MAT_EMISSIVE_SOUL_TORCH) {
            float flameMask = smoothstep(0.18, 0.50, lum) + smoothstep(0.40, 0.70, sat) * 0.4;
            m.emission = saturate(flameMask) * 3.8;
            m.roughness = 0.75;
        } else if (matCode == MAT_EMISSIVE_LANTERN || matCode == MAT_EMISSIVE_SOUL_LANTERN) {
            float glassGlow = smoothstep(0.16, 0.45, lum);
            m.emission = glassGlow * 3.2;
            m.metallic = (1.0 - glassGlow) * 0.85;
            m.roughness = mix(0.28, 0.20, glassGlow);
        } else if (matCode == MAT_EMISSIVE_MAGMA) {
            float crackGlow = smoothstep(0.08, 0.35, albedoLin.r - albedoLin.b * 0.8);
            m.emission = crackGlow * 2.8;
            m.roughness = mix(0.85, 0.40, crackGlow);
        } else if (matCode == MAT_EMISSIVE_REDSTONE) {
            float redGlow = smoothstep(0.12, 0.38, albedoLin.r - max(albedoLin.g, albedoLin.b));
            m.emission = redGlow * 2.6;
            m.roughness = 0.65;
        } else if (matCode == MAT_EMISSIVE_AMETHYST_BUD) {
            m.emission = smoothstep(0.12, 0.45, lum) * 1.4;
            m.roughness = 0.14;
            m.f0Scalar = 0.09;
        } else if (matCode == MAT_EMISSIVE_WARM_SELECTIVE) {
            float warmGlow = smoothstep(0.22, 0.58, albedoLin.r + albedoLin.g * 0.6);
            m.emission = warmGlow * 2.4;
            m.roughness = 0.72;
        } else if (matCode == MAT_EMISSIVE_ARCANE_SCULK) {
            float cyanGlow = smoothstep(0.08, 0.32, albedoLin.b + albedoLin.g - albedoLin.r);
            m.emission = cyanGlow * 2.6;
            m.roughness = 0.45;
        } else if (matCode == MAT_EMISSIVE_END_CRYSTAL) {
            m.emission = 3.8;
            m.roughness = 0.08;
            m.f0Scalar = 0.14;
        } else if (matCode == MAT_EMISSIVE_GLOWSTONE || matCode == MAT_EMISSIVE_SEA_LANTERN ||
                   matCode == MAT_EMISSIVE_REDSTONE_LAMP || matCode == MAT_EMISSIVE_SHROOMLIGHT ||
                   matCode == MAT_EMISSIVE_END_ROD || matCode == MAT_EMISSIVE_BEACON ||
                   matCode == MAT_EMISSIVE_FROG_OCHRE || matCode == MAT_EMISSIVE_FROG_VERDANT ||
                   matCode == MAT_EMISSIVE_FROG_PEARL || matCode == MAT_EMISSIVE_COPPER_BULB) {
            m.emission = mix(1.4, 3.2, smoothstep(0.10, 0.60, lum));
            m.roughness = 0.30;
        } else {
            m.emission = mix(1.2, 3.0, smoothstep(0.12, 0.50, lum));
            m.roughness = 0.45;
        }
    }

    return m;
}

#endif
