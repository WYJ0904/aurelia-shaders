// =============================================================================
// Aurelia Shaders - Basic Lines & Block Selection Outline Pass
// =============================================================================

#include "/lib/common.glsl"

#ifdef VERTEX_SHADER

out vec4 vColor;

void main() {
    vColor = gl_Color;
    gl_Position = ftransform();
}

#endif

#ifdef FRAGMENT_SHADER

in vec4 vColor;

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 outColor;

void main() {
    if (vColor.a < 0.01) discard;
    outColor = vec4(toLinear(vColor.rgb), vColor.a);
}

#endif
