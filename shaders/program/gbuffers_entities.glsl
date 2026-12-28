// =============================================================================
// Aurelia Shaders - Entities & Block Entities G-Buffer (End Crystal Glow & Voxel)
// =============================================================================

#include "/lib/common.glsl"
#include "/lib/pbr.glsl"
#include "/lib/voxel_light.glsl"

#ifdef VERTEX_SHADER

uniform mat4 gbufferModelViewInverse;
uniform float viewWidth;
uniform float viewHeight;
uniform int frameCounter;

out vec2 vTexCoord;
out vec2 vLmCoord;
out vec4 vColor;
out vec3 vViewNormal;
out vec3 vFeetPos;

void main() {
    vTexCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    vec2 lmRaw = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    vLmCoord = saturate((lmRaw - 0.03125) / 0.9375);

    vColor = gl_Color;
    vViewNormal = normalize(gl_NormalMatrix * gl_Normal);

    vec4 viewPos = gl_ModelViewMatrix * gl_Vertex;
    vFeetPos = (gbufferModelViewInverse * viewPos).xyz;

    vec4 clipPos = gl_ProjectionMatrix * viewPos;
    #if TAA_ENABLED == 1 && !defined(IS_HAND)
        clipPos.xy += getTAAJitter(frameCounter, viewWidth, viewHeight) * clipPos.w;
    #endif
    gl_Position = clipPos;
}

#endif

#ifdef FRAGMENT_SHADER

uniform sampler2D gtexture;
uniform float alphaTestRef;
uniform vec4 entityColor;
uniform vec3 cameraPosition;
uniform int entityId;
uniform int blockEntityId;

#if VOXEL_GI_QUALITY >= 1 && defined(IS_ENTITY)
layout(r32ui) uniform uimage3D voxelBlockImg;
#endif

in vec2 vTexCoord;
in vec2 vLmCoord;
in vec4 vColor;
in vec3 vViewNormal;
in vec3 vFeetPos;

/* RENDERTARGETS: 0,1,2,3 */
layout(location = 0) out vec4 outAlbedo;
layout(location = 1) out vec4 outNormals;
layout(location = 2) out vec4 outLightMat;
layout(location = 3) out vec4 outPBR;

void main() {
    vec4 tex = texture(gtexture, vTexCoord) * vColor;
    if (tex.a < alphaTestRef) discard;

    // Hurt flash / creeper charge overlay
    vec3 srgb = mix(tex.rgb, entityColor.rgb, entityColor.a);
    vec3 linAlbedo = toLinear(srgb);

    int matCode = MAT_ENTITY;
    float roughness = 0.72;
    float metallic  = 0.0;
    float emission  = 0.0;
    float f0Scalar  = 0.04;

    #ifdef IS_HAND
        matCode = MAT_HAND;
        roughness = 0.52;
        // Detect bright emissive parts on held items (torches, lanterns, glowstone, lava bucket)
        float lum = luminance(linAlbedo);
        if (vLmCoord.x > 0.85 && lum > 0.25) {
            emission = smoothstep(0.20, 0.55, lum) * 2.2;
        }
    #elif defined(IS_ENTITY)
        if (entityId == 10500) {
            // End Crystal: vivid glowing magenta-violet crystal + injects live voxel light!
            matCode = MAT_EMISSIVE_END_CRYSTAL;
            roughness = 0.08;
            f0Scalar = 0.14;
            emission = 4.2;
            linAlbedo = mix(linAlbedo, vec3(0.95, 0.35, 1.0), 0.35);

            #if VOXEL_GI_QUALITY >= 1
                ivec3 vc = feetToVoxelCoord(vFeetPos, cameraPosition);
                if (isInsideVoxelGrid(vc)) {
                    imageAtomicMax(voxelBlockImg, vc, packVoxelEntry(41u, vec3(0.95, 0.35, 1.0)));
                }
            #endif
        } else if (entityId == 10501) {
            // Blaze, Magma Cube, Fireball
            matCode = MAT_EMISSIVE_FIRE_ENTITY;
            emission = 3.2;
            #if VOXEL_GI_QUALITY >= 1
                ivec3 vc = feetToVoxelCoord(vFeetPos, cameraPosition);
                if (isInsideVoxelGrid(vc)) {
                    imageAtomicMax(voxelBlockImg, vc, packVoxelEntry(42u, vec3(1.0, 0.5, 0.12)));
                }
            #endif
        } else if (entityId == 10502) {
            // Glow Squid, Allay, XP Orb
            matCode = MAT_EMISSIVE_GLOW_ENTITY;
            emission = 2.4;
        } else if (entityId == 10503) {
            // Lightning Bolt
            emission = 8.0;
            linAlbedo = vec3(0.85, 0.92, 1.0);
        }
    #elif defined(IS_BLOCK_ENTITY)
        // End Portal / End Gateway / Beacon / Enchanting Table / Chests
        if (blockEntityId == 10318 || blockEntityId == 10322) {
            matCode = MAT_EMISSIVE_BEACON;
            emission = 3.4;
        } else if (blockEntityId == 10401) {
            matCode = MAT_METAL_GOLD;
            metallic = 0.95;
            roughness = 0.18;
        }
    #endif

    vec3 flatN = normalize(vViewNormal);
    outAlbedo   = vec4(linAlbedo, 1.0);
    outNormals  = vec4(encodeNormal(flatN), encodeNormal(flatN));
    outLightMat = vec4(vLmCoord.x, vLmCoord.y, float(matCode) / 255.0, 1.0);
    outPBR      = vec4(roughness, metallic, emission, f0Scalar);
}

#endif
