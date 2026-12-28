// =============================================================================
// Aurelia Shaders - Deferred Pass 0: Ground-Truth Ambient Occlusion (GTAO)
// =============================================================================

#include "/lib/common.glsl"

#ifdef VERTEX_SHADER

out vec2 vTexCoord;

void main() {
    vTexCoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    gl_Position = ftransform();
}

#endif

#ifdef FRAGMENT_SHADER

uniform sampler2D colortex1;
uniform sampler2D depthtex0;
uniform mat4 gbufferProjection;
uniform mat4 gbufferProjectionInverse;
uniform float viewWidth;
uniform float viewHeight;
uniform int frameCounter;

in vec2 vTexCoord;

/* RENDERTARGETS: 5 */
layout(location = 0) out vec4 outAO;

void main() {
    float depth = texture(depthtex0, vTexCoord).r;
    if (depth >= 0.99999) {
        outAO = vec4(1.0);
        return;
    }

    vec3 viewPos = screenToView(vec3(vTexCoord, depth), gbufferProjectionInverse);
    float dist = length(viewPos);
    if (dist > 96.0) {
        outAO = vec4(1.0);
        return;
    }

    vec4 normPacked = texture(colortex1, vTexCoord);
    vec3 viewNormal = decodeNormal(normPacked.ba); // Use flat geometric normal for artifact-free AO!

    #if AO_QUALITY == 0
        const int DIRS = 4;
        const int STEPS = 2;
    #elif AO_QUALITY == 1
        const int DIRS = 6;
        const int STEPS = 3;
    #elif AO_QUALITY == 2
        const int DIRS = 8;
        const int STEPS = 3;
    #else
        const int DIRS = 12;
        const int STEPS = 4;
    #endif

    float dither = temporalIGN(gl_FragCoord.xy, frameCounter);
    float baseAngle = dither * TAU;

    // World-space AO radius (~1.4 blocks) projected to screen radius
    float worldRadius = 1.45;
    float screenRadius = clamp((worldRadius * gbufferProjection[1][1]) / max(-viewPos.z, 0.35), 0.004, 0.085);
    vec2 aspectScale = vec2(viewHeight / viewWidth, 1.0);

    float occSum = 0.0;
    float totalSamples = 0.0;

    for (int d = 0; d < DIRS; d++) {
        float ang = baseAngle + (float(d) / float(DIRS)) * TAU;
        vec2 dir = vec2(cos(ang), sin(ang)) * aspectScale;

        float maxHorizon = 0.0;
        for (int s = 1; s <= STEPS; s++) {
            float frac = (float(s) - 0.35 + 0.35 * fract(dither * 3.7 + float(d) * 0.23)) / float(STEPS);
            vec2 sampleUV = vTexCoord + dir * (screenRadius * frac);
            if (any(lessThan(sampleUV, vec2(0.001))) || any(greaterThan(sampleUV, vec2(0.999)))) continue;

            float sd = texture(depthtex0, sampleUV).r;
            if (sd >= 0.99999) continue;

            vec3 sView = screenToView(vec3(sampleUV, sd), gbufferProjectionInverse);
            vec3 delta = sView - viewPos;
            float len = length(delta);
            if (len < 0.04 || len > worldRadius * 2.2) continue;

            float cosH = dot(delta / len, viewNormal);
            float rangeFalloff = saturate(1.0 - sqr(len / (worldRadius * 2.0)));
            float contrib = saturate(cosH - 0.08) * rangeFalloff;
            maxHorizon = max(maxHorizon, contrib);
        }

        occSum += maxHorizon;
        totalSamples += 1.0;
    }

    float ao = 1.0 - saturate((occSum / max(totalSamples, 1.0)) * 1.15);
    ao = mix(ao, 1.0, smoothstep(64.0, 96.0, dist));
    outAO = vec4(clamp(ao, 0.18, 1.0), 1.0, 1.0, 1.0);
}

#endif
