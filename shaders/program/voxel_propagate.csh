// =============================================================================
// Aurelia Shaders - 3D Voxel Colored Light Flood-Fill & 1-Bounce GI Compute Pass
// Runs 2 passes per frame:
//   Pass 0 (deferred.csh):  voxelLightTexA -> voxelLightImgB (with camera shift)
//   Pass 1 (deferred1.csh): voxelLightTexB -> voxelLightImgA (in-place refinement)
// =============================================================================

#include "/lib/common.glsl"
#include "/lib/voxel_light.glsl"

layout(local_size_x = 8, local_size_y = 4, local_size_z = 8) in;

const ivec3 workGroups = ivec3(12, 16, 12);

uniform usampler3D voxelBlockTex;
uniform sampler3D  voxelLightTexA;
uniform sampler3D  voxelLightTexB;

#ifdef VOXEL_PASS_0
layout(rgba16f) uniform writeonly image3D voxelLightImgB;
#else
layout(rgba16f) uniform writeonly image3D voxelLightImgA;
#endif

uniform vec3 cameraPosition;
uniform vec3 previousCameraPosition;
uniform float frameTimeCounter;

vec4 fetchPrevLight(ivec3 c) {
    if (!isInsideVoxelGrid(c)) return vec4(0.0);
    #ifdef VOXEL_PASS_0
        return texelFetch(voxelLightTexA, c, 0);
    #else
        return texelFetch(voxelLightTexB, c, 0);
    #endif
}

void main() {
    ivec3 gid = ivec3(gl_GlobalInvocationID.xyz);
    if (!isInsideVoxelGrid(gid)) return;

    #if VOXEL_GI_QUALITY == 0
        #ifdef VOXEL_PASS_0
            imageStore(voxelLightImgB, gid, vec4(0.0));
        #else
            imageStore(voxelLightImgA, gid, vec4(0.0));
        #endif
        return;
    #endif

    // Shift read coordinates by integer camera movement on Pass 0 so volume tracks player seamlessly!
    ivec3 shift = ivec3(0);
    #ifdef VOXEL_PASS_0
        shift = ivec3(floor(cameraPosition)) - ivec3(floor(previousCameraPosition));
    #endif

    uint packedBlock = texelFetch(voxelBlockTex, gid, 0).r;
    uint vClass = unpackVoxelClass(packedBlock);

    vec3 outLight = vec3(0.0);

    if (vClass >= 16u) {
        // Active Emissive Source! Inject full physical RGB radiance!
        outLight = getVoxelEmissionColor(vClass, frameTimeCounter);
    } else if (vClass == 1u) {
        // Opaque Solid Block: blocks light flood-fill (true 3D wall occlusion!)
        // On HIGH/ULTRA (VOXEL_GI_QUALITY == 2), store subtle 1-bounce GI albedo-tinted radiance!
        #if VOXEL_GI_QUALITY >= 2
            vec3 blockAlbedo = unpackVoxelAlbedo(packedBlock);
            vec3 bounceSum = vec3(0.0);
            float bounceWeight = 0.0;
            const ivec3 offs[6] = ivec3[6](
                ivec3(1,0,0), ivec3(-1,0,0),
                ivec3(0,1,0), ivec3(0,-1,0),
                ivec3(0,0,1), ivec3(0,0,-1)
            );
            for (int i = 0; i < 6; i++) {
                ivec3 nc = gid + offs[i];
                if (!isInsideVoxelGrid(nc)) continue;
                uint nClass = unpackVoxelClass(texelFetch(voxelBlockTex, nc, 0).r);
                if (nClass != 1u) {
                    bounceSum += fetchPrevLight(nc + shift).rgb;
                    bounceWeight += 1.0;
                }
            }
            if (bounceWeight > 0.0) {
                outLight = (bounceSum / bounceWeight) * blockAlbedo * (0.34 * GI_BOUNCE_STRENGTH);
            }
        #else
            outLight = vec3(0.0);
        #endif
    } else {
        // Air (0) or Translucent Glass/Water (2): 6-neighbor flood-fill propagation!
        vec3 sumLight = vec3(0.0);
        vec3 maxLight = vec3(0.0);
        float weightSum = 0.0;

        const ivec3 offs[6] = ivec3[6](
            ivec3(1,0,0), ivec3(-1,0,0),
            ivec3(0,1,0), ivec3(0,-1,0),
            ivec3(0,0,1), ivec3(0,0,-1)
        );

        for (int i = 0; i < 6; i++) {
            ivec3 nc = gid + offs[i];
            if (!isInsideVoxelGrid(nc)) continue;
            uint nPacked = texelFetch(voxelBlockTex, nc, 0).r;
            uint nClass  = unpackVoxelClass(nPacked);

            vec3 nRad = fetchPrevLight(nc + shift).rgb;
            if (nClass == 1u) {
                // Opaque neighbor only contributes subtle 1-bounce GI (does NOT leak through walls!)
                #if VOXEL_GI_QUALITY >= 2
                    sumLight += nRad * 0.45;
                    weightSum += 0.45;
                #endif
            } else {
                sumLight += nRad;
                maxLight = max(maxLight, nRad);
                weightSum += 1.0;
            }
        }

        vec3 prevSelf = fetchPrevLight(gid + shift).rgb;
        if (weightSum > 0.0) {
            // Blend average propagation + peak preservation for crisp natural distance falloff (~15 block range)
            vec3 avg = sumLight / max(weightSum, 1.0);
            vec3 propagated = mix(avg, maxLight * 0.875, 0.58) * 0.90;

            // Stained glass / water tints light passing through it!
            if (vClass == 2u) {
                vec3 tint = mix(vec3(0.85, 0.95, 1.0), unpackVoxelAlbedo(packedBlock) * 1.35, 0.55);
                propagated *= saturate(tint);
            }

            outLight = mix(prevSelf, propagated, 0.72);
        } else {
            outLight = prevSelf * 0.80;
        }
    }

    // Clamp to safe finite HDR range
    outLight = clamp(outLight, vec3(0.0), vec3(24.0));

    #ifdef VOXEL_PASS_0
        imageStore(voxelLightImgB, gid, vec4(outLight, 1.0));
    #else
        imageStore(voxelLightImgA, gid, vec4(outLight, 1.0));
    #endif
}
