// =============================================================================
// Aurelia Shaders - Textured / Particles G-Buffer (Flames, Embers, Spores, Misc)
// =============================================================================

#include "/lib/common.glsl"

#ifdef VERTEX_SHADER

uniform float viewWidth;
uniform float viewHeight;
uniform int frameCounter;

out vec2 vTexCoord;
out vec2 vLmCoord;
out vec4 vColor;
out vec3 vViewNormal;

void main() {
    vTexCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    vec2 lmRaw = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    vLmCoord = saturate((lmRaw - 0.03125) / 0.9375);

    vColor = gl_Color;
    vViewNormal = normalize(gl_NormalMatrix * gl_Normal);
    if (length(gl_Normal) < 0.001) {
        vViewNormal = vec3(0.0, 0.0, 1.0);
    }

    vec4 clipPos = ftransform();
    #if TAA_ENABLED == 1
        clipPos.xy += getTAAJitter(frameCounter, viewWidth, viewHeight) * clipPos.w;
    #endif
    gl_Position = clipPos;
}

#endif

#ifdef FRAGMENT_SHADER

uniform sampler2D gtexture;
uniform float alphaTestRef;

in vec2 vTexCoord;
in vec2 vLmCoord;
in vec4 vColor;
in vec3 vViewNormal;

/* RENDERTARGETS: 0,1,2,3 */
layout(location = 0) out vec4 outAlbedo;
layout(location = 1) out vec4 outNormals;
layout(location = 2) out vec4 outLightMat;
layout(location = 3) out vec4 outPBR;

void main() {
    vec4 tex = texture(gtexture, vTexCoord) * vColor;
    if (tex.a < max(alphaTestRef, 0.05)) discard;

    vec3 linAlbedo = toLinear(tex.rgb);
    float lum = luminance(linAlbedo);

    // Bright flame/ember/spore particles emit softly!
    float emission = 0.0;
    if (vLmCoord.x > 0.88 && lum > 0.25) {
        emission = smoothstep(0.22, 0.65, lum) * 2.5;
    }

    vec3 n = normalize(vViewNormal);
    outAlbedo   = vec4(linAlbedo, tex.a);
    outNormals  = vec4(encodeNormal(n), encodeNormal(n));
    outLightMat = vec4(vLmCoord.x, vLmCoord.y, float(MAT_DEFAULT) / 255.0, 1.0);
    outPBR      = vec4(0.85, 0.0, emission, 0.03);
}

#endif
