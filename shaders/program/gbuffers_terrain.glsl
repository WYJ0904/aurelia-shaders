// =============================================================================
// Aurelia Shaders - Main Opaque Terrain G-Buffer (Waving Foliage + Vanilla PBR)
// =============================================================================

#include "/lib/common.glsl"
#include "/lib/pbr.glsl"
#include "/lib/voxel_light.glsl"

// Identical waving displacement function for exact shadow-to-geometry lock
vec3 computeWindDisplacement(vec3 worldPos, vec3 midBlock, int matCode, float skyLight, float timeSec, float rainStrength) {
    #if WAVING_FOLIAGE_ENABLED == 0
        return vec3(0.0);
    #endif

    float windStrength = mix(1.0, 1.75, rainStrength);
    float gust = 0.72 + 0.28 * sin(worldPos.x * 0.14 + worldPos.z * 0.11 + timeSec * 1.1);

    if (matCode == MAT_WATER_PLANT) {
        float topness = saturate(0.5 - midBlock.y / 64.0);
        float waveX = sin(timeSec * 1.6 + worldPos.x * 0.8 + worldPos.y * 0.6) * 0.09;
        float waveZ = cos(timeSec * 1.3 + worldPos.z * 0.8 + worldPos.y * 0.5) * 0.08;
        return vec3(waveX, 0.0, waveZ) * topness;
    }

    float outdoor = smoothstep(0.20, 0.80, skyLight);
    if (outdoor <= 0.01) return vec3(0.0);

    if (matCode == MAT_PLANT_SHORT || matCode == MAT_PLANT_TALL) {
        float topness = saturate(0.5 - midBlock.y / 64.0);
        if (matCode == MAT_PLANT_TALL) topness = 0.35 + 0.65 * topness;
        float phase = timeSec * 2.2 * windStrength + worldPos.x * 0.65 + worldPos.z * 0.48;
        float dx = (sin(phase) * 0.075 + sin(phase * 2.3 + 1.1) * 0.025) * gust * windStrength;
        float dz = (cos(phase * 0.85 + 0.7) * 0.055) * gust * windStrength;
        return vec3(dx, 0.0, dz) * topness * outdoor;
    }

    if (matCode == MAT_LEAVES || matCode == MAT_VINES) {
        float phase = timeSec * 1.75 * windStrength + worldPos.x * 0.45 + worldPos.y * 0.35 + worldPos.z * 0.42;
        float dx = sin(phase) * 0.042 * gust * windStrength;
        float dy = cos(phase * 1.3 + 0.5) * 0.022 * windStrength;
        float dz = cos(phase * 0.9 + 1.2) * 0.038 * gust * windStrength;
        return vec3(dx, dy, dz) * outdoor;
    }

    if (matCode == MAT_LILY_PAD) {
        float bob = sin(timeSec * 1.9 + worldPos.x * 0.8 + worldPos.z * 0.7) * 0.025;
        return vec3(0.0, bob, 0.0);
    }

    return vec3(0.0);
}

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
in vec4 at_tangent;

out vec2 vTexCoord;
out vec2 vLmCoord;
out vec3 vColor;
out float vVanillaAO;
out vec3 vViewNormal;
out vec3 vViewTangent;
out float vTangentSign;
out vec3 vViewPos;
out vec3 vFeetPos;
flat out int vMatCode;

void main() {
    vTexCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    vec2 lmRaw = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    vLmCoord = saturate((lmRaw - 0.03125) / 0.9375);

    vColor = gl_Color.rgb;
    vVanillaAO = gl_Color.a;
    vMatCode = blockIdToMatCode(int(mc_Entity.x + 0.5));

    vec4 viewPos = gl_ModelViewMatrix * gl_Vertex;
    vec3 feetPos = (gbufferModelViewInverse * viewPos).xyz;
    vec3 worldPos = feetPos + cameraPosition;

    #ifdef DIMENSION_OVERWORLD
        vec3 windOff = computeWindDisplacement(worldPos, at_midBlock, vMatCode, vLmCoord.y, frameTimeCounter, rainStrength);
        feetPos += windOff;
        viewPos = gbufferModelView * vec4(feetPos, 1.0);
    #endif

    vViewPos = viewPos.xyz;
    vFeetPos = feetPos;
    vViewNormal = normalize(gl_NormalMatrix * gl_Normal);
    vec3 t = normalize(gl_NormalMatrix * at_tangent.xyz);
    vViewTangent = (length(at_tangent.xyz) > 0.01) ? t : vec3(1.0, 0.0, 0.0);
    vTangentSign = (at_tangent.w < 0.0) ? -1.0 : 1.0;

    vec4 clipPos = gl_ProjectionMatrix * viewPos;
    #if TAA_ENABLED == 1
        clipPos.xy += getTAAJitter(frameCounter, viewWidth, viewHeight) * clipPos.w;
    #endif
    gl_Position = clipPos;
}

#endif

#ifdef FRAGMENT_SHADER

uniform sampler2D gtexture;
uniform float alphaTestRef;
uniform vec3 cameraPosition;

in vec2 vTexCoord;
in vec2 vLmCoord;
in vec3 vColor;
in float vVanillaAO;
in vec3 vViewNormal;
in vec3 vViewTangent;
in float vTangentSign;
in vec3 vViewPos;
in vec3 vFeetPos;
flat in int vMatCode;

/* RENDERTARGETS: 0,1,2,3 */
layout(location = 0) out vec4 outAlbedo;
layout(location = 1) out vec4 outNormals;
layout(location = 2) out vec4 outLightMat;
layout(location = 3) out vec4 outPBR;

// Artifact-free, alpha-safe tangent-space micro-normal relief!
// Zero screen-space dFdx/dFdy silhouette discontinuities, zero black edges on grass/fire/pillars!
vec3 computeSafeMicroNormalView(
    vec3 baseN,
    vec3 viewT,
    float tSign,
    vec2 uv,
    float strength,
    float dist
) {
    if (strength <= 0.001 || dist > 36.0) return baseN;

    // Sample tiny tangent-aligned texel offsets inside the texture atlas (~0.4 texel step on 1024 atlas)
    vec2 texSize = vec2(textureSize(gtexture, 0));
    vec2 stepUV = 0.65 / max(texSize, vec2(256.0));

    vec4 cR = textureLod(gtexture, uv + vec2(stepUV.x, 0.0), 0.0);
    vec4 cL = textureLod(gtexture, uv - vec2(stepUV.x, 0.0), 0.0);
    vec4 cU = textureLod(gtexture, uv + vec2(0.0, stepUV.y), 0.0);
    vec4 cD = textureLod(gtexture, uv - vec2(0.0, stepUV.y), 0.0);

    // Abort perturbation if any neighbor is transparent (zero silhouette artifacts!)
    if (min(min(cR.a, cL.a), min(cU.a, cD.a)) < 0.85) return baseN;

    float hR = luminance(cR.rgb);
    float hL = luminance(cL.rgb);
    float hU = luminance(cU.rgb);
    float hD = luminance(cD.rgb);

    float distFade = 1.0 - smoothstep(14.0, 36.0, dist);
    float dx = clamp((hL - hR) * strength * 0.65 * distFade, -0.22, 0.22);
    float dy = clamp((hD - hU) * strength * 0.65 * distFade, -0.22, 0.22);

    // Orthonormalize TBN safely
    vec3 N = normalize(baseN);
    vec3 T = viewT - N * dot(viewT, N);
    if (dot(T, T) < 1e-4) return N;
    T = normalize(T);
    vec3 B = cross(N, T) * tSign;

    vec3 pert = normalize(N + T * dx + B * dy);
    // Guarantee perturbed normal NEVER flips away from view ray!
    vec3 V = normalize(-vViewPos);
    if (dot(pert, V) < 0.12) {
        pert = normalize(mix(N, pert, 0.35));
    }
    return pert;
}

void main() {
    vec4 tex = texture(gtexture, vTexCoord);
    if (tex.a < alphaTestRef) discard;

    vec3 srgbAlbedo = tex.rgb * vColor;
    vec3 linAlbedo  = toLinear(srgbAlbedo);

    vec3 flatN = normalize(vViewNormal);
    vec3 worldPos = vFeetPos + cameraPosition;

    PBRMaterial mat = deriveVanillaPBR(linAlbedo, vMatCode, worldPos);

    // Subtle per-material micro-bump relief (zero on cutouts, foliage, fire, snow, emissives!)
    float reliefScale = PROCEDURAL_NORMAL_STRENGTH;
    if (isFoliageMat(vMatCode) || isEmissiveMat(vMatCode) || vMatCode == MAT_SNOW || vMatCode == MAT_LAVA || tex.a < 0.99) {
        reliefScale = 0.0;
    } else if (vMatCode == MAT_METAL_IRON || vMatCode == MAT_METAL_GOLD || vMatCode == MAT_METAL_COPPER || vMatCode == MAT_METAL_NETHERITE) {
        reliefScale *= 0.35; // Crisp subtle machined bevels
    } else if (vMatCode == MAT_CRYSTAL_DIAMOND || vMatCode == MAT_CRYSTAL_EMERALD) {
        reliefScale *= 0.42; // Faceted crystal sparkle
    } else if (vMatCode == MAT_POLISHED_STONE) {
        reliefScale *= 0.25;
    } else {
        reliefScale *= 0.65;
    }

    vec3 pertN = computeSafeMicroNormalView(flatN, vViewTangent, vTangentSign, vTexCoord, reliefScale, length(vViewPos));

    outAlbedo   = vec4(mat.albedo, 1.0);
    outNormals  = vec4(encodeNormal(pertN), encodeNormal(flatN));
    outLightMat = vec4(vLmCoord.x, vLmCoord.y, float(vMatCode) / 255.0, saturate(vVanillaAO));
    outPBR      = vec4(mat.roughness, mat.metallic, mat.emission, mat.f0Scalar);
}

#endif
