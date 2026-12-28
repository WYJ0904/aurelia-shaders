// =============================================================================
// Aurelia Shaders - Shadow Pass + 3D Voxel Colored Light & Opacity Injection
// =============================================================================

#include "/lib/common.glsl"
#include "/lib/voxel_light.glsl"

// Shared waving displacement (identical in shadow.vsh and gbuffers_terrain.vsh!)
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

uniform mat4 shadowModelView;
uniform mat4 shadowModelViewInverse;
uniform mat4 shadowProjection;
uniform vec3 cameraPosition;
uniform float frameTimeCounter;
uniform float rainStrength;
uniform sampler2D gtexture;

#if VOXEL_GI_QUALITY >= 1
layout(r32ui) uniform uimage3D voxelBlockImg;
#endif

in vec4 mc_Entity;
in vec3 at_midBlock;

out vec2 vTexCoord;
out vec4 vColor;
flat out int vMatCode;

void main() {
    vTexCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    vColor = gl_Color;
    vMatCode = blockIdToMatCode(int(mc_Entity.x + 0.5));

    vec2 lm = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    float skyLight = saturate((lm.y - 0.03125) / 0.9375);

    vec4 viewPos = gl_ModelViewMatrix * gl_Vertex;
    vec3 feetPos = (shadowModelViewInverse * viewPos).xyz;
    vec3 worldPos = feetPos + cameraPosition;

    // 3D Voxel Grid Injection (360-degree around player in Overworld, Nether, and End!)
    #if VOXEL_GI_QUALITY >= 1
        vec3 blockCenterFeet = feetPos + at_midBlock / 64.0;
        ivec3 vc = feetToVoxelCoord(blockCenterFeet, cameraPosition);
        if (isInsideVoxelGrid(vc)) {
            uint vClass = matCodeToVoxelClass(vMatCode);
            if (vClass > 0u) {
                vec3 texSample = textureLod(gtexture, vTexCoord, 2.0).rgb * gl_Color.rgb;
                uint packed = packVoxelEntry(vClass, texSample);
                imageAtomicMax(voxelBlockImg, vc, packed);
            }
        }
    #endif

    // Apply synchronized foliage waving in shadow pass
    #ifdef DIMENSION_OVERWORLD
        vec3 windOff = computeWindDisplacement(worldPos, at_midBlock, vMatCode, skyLight, frameTimeCounter, rainStrength);
        feetPos += windOff;
    #endif

    vec4 finalShadowView = shadowModelView * vec4(feetPos, 1.0);
    vec4 shadowClip = shadowProjection * finalShadowView;
    shadowClip.xyz = distortShadowPos(shadowClip.xyz);

    #ifdef DIMENSION_NETHER
        // In Nether we only use shadow pass for 360-degree voxel light injection; cull rasterization for speed!
        gl_Position = vec4(-2.0, -2.0, -2.0, 1.0);
    #else
        gl_Position = shadowClip;
    #endif
}

#endif

#ifdef FRAGMENT_SHADER

uniform sampler2D gtexture;
uniform float alphaTestRef;

in vec2 vTexCoord;
in vec4 vColor;
flat in int vMatCode;

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 outShadowColor0;

void main() {
    vec4 tex = texture(gtexture, vTexCoord) * vColor;
    if (tex.a < alphaTestRef && vMatCode != MAT_WATER && vMatCode != MAT_GLASS_CLEAR && vMatCode != MAT_GLASS_STAINED) {
        discard;
    }

    if (vMatCode == MAT_WATER) {
        // Water transmits light with soft turquoise tint (alpha < 0.25 signals water in shadow sampler)
        outShadowColor0 = vec4(0.65, 0.88, 0.96, 0.15);
    } else if (vMatCode == MAT_GLASS_STAINED || vMatCode == MAT_GLASS_CLEAR || vMatCode == MAT_ICE) {
        // Stained glass casts rich colored shadows!
        outShadowColor0 = vec4(tex.rgb, clamp(tex.a, 0.28, 0.95));
    } else {
        outShadowColor0 = vec4(tex.rgb, tex.a);
    }
}

#endif
