// =============================================================================
// Aurelia Shaders - Cinematic Rain & Snow Weather Pass (Post-Deferred)
// =============================================================================

#include "/lib/common.glsl"
#include "/lib/atmosphere.glsl"

#ifdef VERTEX_SHADER

uniform float frameTimeCounter;
uniform float rainStrength;
uniform mat4 gbufferModelViewInverse;
uniform float viewWidth;
uniform float viewHeight;
uniform int frameCounter;

out vec2 vTexCoord;
out vec2 vLmCoord;
out vec4 vColor;
out vec3 vFeetPos;

void main() {
    vTexCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    vec2 lmRaw = (gl_TextureMatrix[1] * gl_MultiTexCoord1).xy;
    vLmCoord = saturate((lmRaw - 0.03125) / 0.9375);
    vColor = gl_Color;

    vec4 viewPos = gl_ModelViewMatrix * gl_Vertex;
    vec3 feetPos = (gbufferModelViewInverse * viewPos).xyz;

    // Subtle natural wind slant for falling rain & drifting snow!
    float windTilt = (feetPos.y) * 0.065 * (0.6 + 0.4 * sin(frameTimeCounter * 0.7));
    feetPos.x += windTilt;
    feetPos.z += windTilt * 0.45;
    vFeetPos = feetPos;

    vec4 clipPos = gl_ProjectionMatrix * (gl_ModelViewMatrix * gl_Vertex);
    #if TAA_ENABLED == 1
        clipPos.xy += getTAAJitter(frameCounter, viewWidth, viewHeight) * clipPos.w;
    #endif
    gl_Position = clipPos;
}

#endif

#ifdef FRAGMENT_SHADER

uniform sampler2D gtexture;
uniform vec3 sunPosition;
uniform vec3 moonPosition;
uniform mat4 gbufferModelViewInverse;
uniform float rainStrength;
uniform int isEyeInWater;

in vec2 vTexCoord;
in vec2 vLmCoord;
in vec4 vColor;
in vec3 vFeetPos;

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 outColor;

void main() {
    if (isEyeInWater == 1) discard;

    vec4 tex = texture(gtexture, vTexCoord) * vColor;
    if (tex.a < 0.08) discard;

    // Soft natural distance fade so rain right in front of the camera doesn't obscure vision
    float dist = length(vFeetPos);
    float nearFade = smoothstep(0.8, 3.2, dist);
    float farFade  = 1.0 - smoothstep(22.0, 48.0, dist);

    vec3 sunDir  = normalize(mat3(gbufferModelViewInverse) * normalize(sunPosition));
    vec3 moonDir = normalize(mat3(gbufferModelViewInverse) * normalize(moonPosition));
    vec3 skyAmb, groundAmb;
    getOverworldAmbient(sunDir, moonDir, rainStrength, skyAmb, groundAmb);

    // Rain catches both sky light and nearby warm torch/lantern glow!
    vec3 torchLit = vec3(1.0, 0.62, 0.28) * pow(vLmCoord.x, 2.2) * 1.35;
    vec3 rainLight = skyAmb * 1.15 * vLmCoord.y + torchLit + vec3(0.03, 0.04, 0.06);

    // Detect rain vs snow by color saturation (rain is blue-tinted in vanilla texture, snow is white)
    bool isSnow = (tex.r > 0.75 && tex.g > 0.75 && tex.b > 0.75);
    vec3 col = isSnow ? (toLinear(tex.rgb) * rainLight * 1.25) : (vec3(0.62, 0.74, 0.88) * rainLight * 0.95);
    float alpha = tex.a * (isSnow ? 0.62 : 0.34) * nearFade * farFade;

    outColor = vec4(col, alpha);
}

#endif
