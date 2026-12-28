// =============================================================================
// Aurelia Shaders - Translucent Held Items (Glass, Ice, Potions in Hand)
// =============================================================================

#include "/lib/common.glsl"
#include "/lib/atmosphere.glsl"

#ifdef VERTEX_SHADER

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
    gl_Position = ftransform();
}

#endif

#ifdef FRAGMENT_SHADER

uniform sampler2D gtexture;
uniform float alphaTestRef;

in vec2 vTexCoord;
in vec2 vLmCoord;
in vec4 vColor;
in vec3 vViewNormal;

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 outColor;

void main() {
    vec4 tex = texture(gtexture, vTexCoord) * vColor;
    if (tex.a < max(alphaTestRef, 0.02)) discard;

    vec3 lin = toLinear(tex.rgb);
    float light = 0.25 + 0.75 * max(vLmCoord.x, vLmCoord.y);
    outColor = vec4(lin * light, tex.a);
}

#endif
