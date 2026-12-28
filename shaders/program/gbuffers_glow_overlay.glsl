// =============================================================================
// Aurelia Shaders - Glowing Eyes (Enderman/Spider) & Enchantment Glint Pass
// =============================================================================

#include "/lib/common.glsl"

#ifdef VERTEX_SHADER

uniform float viewWidth;
uniform float viewHeight;
uniform int frameCounter;

out vec2 vTexCoord;
out vec4 vColor;

void main() {
    vTexCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    vColor = gl_Color;
    vec4 clipPos = ftransform();
    #if TAA_ENABLED == 1
        clipPos.xy += getTAAJitter(frameCounter, viewWidth, viewHeight) * clipPos.w;
    #endif
    gl_Position = clipPos;
}

#endif

#ifdef FRAGMENT_SHADER

uniform sampler2D gtexture;

in vec2 vTexCoord;
in vec4 vColor;

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 outColor;

void main() {
    vec4 tex = texture(gtexture, vTexCoord) * vColor;
    if (tex.a < 0.02) discard;
    outColor = vec4(toLinear(tex.rgb) * 2.2, tex.a);
}

#endif
