// =============================================================================
// Aurelia Shaders - Sky Placeholder (Deferred1 renders full procedural sky/clouds)
// =============================================================================

#include "/lib/common.glsl"

#ifdef VERTEX_SHADER

void main() {
    gl_Position = ftransform();
}

#endif

#ifdef FRAGMENT_SHADER

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 outColor;

void main() {
    // Alpha = 0.0 signals sky to deferred lighting pass
    outColor = vec4(0.0, 0.0, 0.0, 0.0);
}

#endif
