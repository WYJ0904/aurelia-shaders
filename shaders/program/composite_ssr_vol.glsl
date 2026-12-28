// =============================================================================
// Aurelia Shaders - Composite Pass 0:
//   1. Screen-Space Reflections on Rain Puddles, Metals & Crystals!
//   2. Underwater Distortion & Volumetric Tyndall Sunbeams
//   3. Overworld Forest/Cloud Volumetric Godrays & Aerial Perspective Fog
//   4. Nether Layered Thermal Volumetric Fog & Heat Wave Distortion
//   5. End Abyssal Spatial Depth Fog
// =============================================================================

#include "/lib/common.glsl"
#include "/lib/reflections.glsl"
#include "/lib/volumetrics.glsl"

/*
const int colortex0Format = RGBA16F;
const int colortex1Format = RGBA16F;
const int colortex2Format = RGBA16F;
const int colortex3Format = RGBA16F;
const int colortex4Format = RGBA16F;
const int colortex5Format = RGBA16F;
const int colortex6Format = RGBA16F;
const int colortex7Format = RGBA16F;

const bool colortex7Clear = false;
*/

#ifdef VERTEX_SHADER

out vec2 vTexCoord;

void main() {
    vTexCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    gl_Position = ftransform();
}

#endif

#ifdef FRAGMENT_SHADER

uniform sampler2D colortex0;    // Current HDR Scene (Opaque + Water/Glass/Weather)
uniform sampler2D colortex3;    // Opaque PBR (r=rough, g=metal, b=emiss, a=f0)
uniform sampler2D colortex4;    // Opaque Lit HDR Snapshot (for SSR)
uniform sampler2D colortex6;    // SSR Hint (rg=wet view normal, b=wet roughness, a=ssr mask)
uniform sampler2D depthtex0;    // All geometry depth (incl. water/glass)
uniform sampler2D depthtex1;    // Opaque geometry depth
uniform sampler2D shadowtex0;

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
uniform float far;
uniform int frameCounter;
uniform int isEyeInWater;

in vec2 vTexCoord;

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 outColor;

void main() {
    float dither = temporalIGN(gl_FragCoord.xy, frameCounter);
    vec2 sampleUV = vTexCoord;

    float rawDepth0 = texture(depthtex0, sampleUV).r;
    vec3 rawViewPos = screenToView(vec3(sampleUV, rawDepth0), gbufferProjectionInverse);
    float rawDist   = length(rawViewPos);
    vec3 rawFeetPos = viewToFeet(rawViewPos, gbufferModelViewInverse);
    vec3 rawWorldPos= rawFeetPos + cameraPosition;

    // =========================================================================
    // 1. UNDERWATER REFRACTIVE DISTORTION & NETHER HEAT-WAVE SHIMMER!
    // =========================================================================
    #ifdef DIMENSION_OVERWORLD
    if (isEyeInWater == 1) {
        // Gentle, natural underwater refractive ripple (subtle enough to stay crystal readable!)
        vec2 uwOff = vec2(
            sin(sampleUV.y * 22.0 + frameTimeCounter * 2.4) + cos(sampleUV.x * 16.0 - frameTimeCounter * 1.8),
            cos(sampleUV.x * 20.0 + frameTimeCounter * 2.1) - sin(sampleUV.y * 14.0 + frameTimeCounter * 1.6)
        ) * 0.0018 * WATER_REFRACTION_STRENGTH * smoothstep(0.6, 5.0, rawDist);
        sampleUV = clamp(sampleUV + uwOff, vec2(0.002), vec2(0.998));
    }
    #elif defined(DIMENSION_NETHER)
    {
        NetherBiomePalette np = getNetherPalette(fogColor);
        vec2 heatOff = computeNetherHeatWarp(sampleUV, rawDist, rawWorldPos, frameTimeCounter, np.heatIntensity);
        sampleUV = clamp(sampleUV + heatOff, vec2(0.002), vec2(0.998));
    }
    #endif

    vec3 color  = texture(colortex0, sampleUV).rgb;
    float depth0 = texture(depthtex0, sampleUV).r;
    float depth1 = texture(depthtex1, sampleUV).r;
    bool isSky   = (depth0 >= 0.99999);

    vec3 viewPos  = screenToView(vec3(sampleUV, isSky ? 1.0 : depth0), gbufferProjectionInverse);
    vec3 feetPos  = viewToFeet(viewPos, gbufferModelViewInverse);
    float linDist = isSky ? far : length(viewPos);

    // =========================================================================
    // 2. SCREEN-SPACE REFLECTIONS ON RAIN PUDDLES, METALS & CRYSTALS!
    // =========================================================================
    if (!isSky && abs(depth0 - depth1) < 1e-5 && isEyeInWater == 0) {
        vec4 hint = texture(colortex6, sampleUV);
        float ssrMask = hint.a;
        if (ssrMask > 0.02) {
            vec3 wetN_view = decodeNormal(hint.rg);
            float wetRough = hint.b;
            SSRResult ssr = traceSSR(
                colortex4, depthtex1, viewPos, wetN_view, wetRough,
                gbufferProjection, gbufferProjectionInverse, dither
            );
            if (ssr.confidence > 0.001) {
                vec4 pbr = texture(colortex3, sampleUV);
                vec3 metalTint = mix(vec3(1.0), clamp(color * 1.5, vec3(0.35), vec3(1.4)), pbr.g * 0.65);
                color = mix(color, ssr.color * metalTint, saturate(ssrMask * ssr.confidence * 0.85));
            }
        }
    }

    // =========================================================================
    // 3. VOLUMETRIC LIGHTING, UNDERWATER TYNDALL SHAFTS & AERIAL PERSPECTIVE!
    // =========================================================================
    vec3 sunDir  = normalize(mat3(gbufferModelViewInverse) * normalize(sunPosition));
    vec3 moonDir = normalize(mat3(gbufferModelViewInverse) * normalize(moonPosition));

    #ifdef DIMENSION_NETHER
        vec4 nVol = computeNetherVolumetrics(
            vec3(0.0), feetPos, linDist, cameraPosition, fogColor, frameTimeCounter, dither
        );
        color = color * nVol.a + nVol.rgb;

    #elif defined(DIMENSION_END)
        if (!isSky) {
            vec4 eVol = computeEndVolumetrics(
                vec3(0.0), feetPos, linDist, cameraPosition, frameTimeCounter, dither
            );
            color = color * eVol.a + eVol.rgb;

            // Smooth far-distance blend into cosmic void sky
            vec3 dirWorld = normalize(feetPos);
            vec3 voidSky = evalEndSky(dirWorld, frameTimeCounter, false);
            float farFog = smoothstep(far * 0.55, far * 1.05, linDist);
            color = mix(color, voidSky, farFog * 0.88);
        }

    #else
        // OVERWORLD
        if (isEyeInWater == 1) {
            // Underwater Volumetric Tyndall Beams + Depth-Aware Turquoise-Sapphire Attenuation!
            vec4 uwVol = computeUnderwaterVolumetrics(
                shadowtex0, vec3(0.0), feetPos, linDist, cameraPosition,
                sunDir, moonDir, shadowModelView, shadowProjection,
                rainStrength, frameTimeCounter, dither
            );
            // Smooth spectral color shift with distance (red absorbs faster than blue-green!)
            vec3 uwTrans = exp(-min(linDist, 75.0) * vec3(0.048, 0.020, 0.014) / max(WATER_CLARITY, 0.35));
            color = color * uwTrans + uwVol.rgb;
        } else {
            // Aerial Perspective Atmospheric Distance Fog (blends far mountains seamlessly into sky!)
            if (!isSky) {
                vec3 dirWorld = normalize(feetPos);
                vec3 fogSky = evalOverworldSky(vec3(dirWorld.x, max(dirWorld.y, 0.02), dirWorld.z), sunDir, moonDir, rainStrength, frameTimeCounter, false);
                float fogRate = mix(0.0022, 0.0075, rainStrength) * FOG_DENSITY;
                float distFog = 1.0 - exp(-max(linDist - 18.0, 0.0) * fogRate);
                float farFade = smoothstep(far * 0.65, far * 1.02, linDist);
                float totalFog = saturate(max(distFog * 0.72, farFade * 0.92));
                color = mix(color, fogSky, totalFog);
            }

            // Overworld Forest & Cloud Volumetric Godrays!
            vec4 vl = computeOverworldVolumetrics(
                shadowtex0, vec3(0.0), feetPos, linDist, isSky, cameraPosition,
                sunDir, moonDir, shadowModelView, shadowProjection,
                rainStrength, frameTimeCounter, dither
            );
            color = color * vl.a + vl.rgb;
        }
    #endif

    outColor = vec4(max(color, vec3(0.0)), 1.0);
}

#endif
