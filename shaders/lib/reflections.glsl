#ifndef AURELIA_REFLECTIONS_GLSL
#define AURELIA_REFLECTIONS_GLSL

#include "/lib/common.glsl"

// =============================================================================
// Aurelia Shaders - Screen-Space Reflections (SSR) with Binary Refinement
// Used on Water, Rain Puddles, Glass, Ice, Metals, and Crystals
// =============================================================================

struct SSRResult {
    vec3  color;
    float confidence; // 0 = miss (use sky/env fallback), 1 = clean hit
};

SSRResult traceSSR(
    sampler2D colorTex,
    sampler2D depthTex,
    vec3 viewPos,
    vec3 viewNormal,
    float roughness,
    mat4 proj,
    mat4 projInv,
    float dither
) {
    SSRResult res;
    res.color = vec3(0.0);
    res.confidence = 0.0;

    // Skip SSR for very matte surfaces (saves GPU time & eliminates grainy artifacts)
    if (roughness > 0.62) return res;

    vec3 viewDir = normalize(viewPos);
    vec3 reflDir = reflect(viewDir, viewNormal);

    // Rays heading strictly back toward camera rarely hit valid visible geometry
    if (reflDir.z > 0.35) return res;

    #if SSR_QUALITY == 0
        const int MAX_STEPS = 12;
        const int BIN_STEPS = 3;
    #elif SSR_QUALITY == 1
        const int MAX_STEPS = 24;
        const int BIN_STEPS = 4;
    #elif SSR_QUALITY == 2
        const int MAX_STEPS = 36;
        const int BIN_STEPS = 5;
    #else
        const int MAX_STEPS = 48;
        const int BIN_STEPS = 6;
    #endif

    // Subtle tangent jitter for rough glossy reflections (TAA smooths it cleanly!)
    if (roughness > 0.08) {
        vec3 upVec = abs(reflDir.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
        vec3 t1 = normalize(cross(reflDir, upVec));
        vec3 t2 = cross(reflDir, t1);
        float spread = sqr(roughness) * 0.22;
        float a = dither * TAU;
        reflDir = normalize(reflDir + (t1 * cos(a) + t2 * sin(a)) * spread * (0.4 + 0.6 * fract(dither * 7.13)));
    }

    // Start ray slightly offset from surface along normal to avoid self-intersection
    vec3 rayPos = viewPos + viewNormal * clamp(length(viewPos) * 0.008, 0.03, 0.35);
    float stepSize = clamp(length(viewPos) * 0.035, 0.14, 1.2);

    vec3 prevPos = rayPos;
    bool hit = false;
    vec3 hitScreen = vec3(0.0);

    for (int i = 0; i < MAX_STEPS; i++) {
        prevPos = rayPos;
        rayPos += reflDir * stepSize * (0.65 + 0.70 * dither);
        stepSize *= 1.14; // Exponential growth covers both near & distant reflections!

        if (rayPos.z >= -0.05) break; // Behind near plane

        vec3 sp = viewToScreen(rayPos, proj);
        if (any(lessThan(sp.xy, vec2(0.001))) || any(greaterThan(sp.xy, vec2(0.999)))) {
            break;
        }

        float sceneDepth = texture(depthTex, sp.xy).r;
        if (sceneDepth >= 0.99999) continue; // Sky pixel

        vec3 sceneView = screenToView(vec3(sp.xy, sceneDepth), projInv);
        float thickness = max(stepSize * 1.45, abs(rayPos.z) * 0.06);
        float dz = sceneView.z - rayPos.z; // Positive means ray went behind scene geometry

        if (dz > 0.0 && dz < thickness) {
            hit = true;
            // Binary search refinement between prevPos and rayPos!
            vec3 lo = prevPos;
            vec3 hi = rayPos;
            for (int b = 0; b < BIN_STEPS; b++) {
                vec3 mid = (lo + hi) * 0.5;
                vec3 msp = viewToScreen(mid, proj);
                float md = texture(depthTex, msp.xy).r;
                vec3 mview = screenToView(vec3(msp.xy, md), projInv);
                if (mview.z - mid.z > 0.0) {
                    hi = mid;
                    hitScreen = msp;
                } else {
                    lo = mid;
                }
            }
            if (hitScreen.z <= 0.0) hitScreen = sp;
            break;
        }
    }

    if (hit) {
        // Verify final hit is not sky
        float finalD = texture(depthTex, hitScreen.xy).r;
        if (finalD < 0.99995) {
            res.color = texture(colorTex, hitScreen.xy).rgb;

            // Smooth vignette fade near screen edges so reflections never clip harshly
            vec2 edge = smoothstep(vec2(0.0), vec2(0.10), hitScreen.xy)
                      * smoothstep(vec2(1.0), vec2(0.90), hitScreen.xy);
            float edgeFade = edge.x * edge.y;
            float backFade = smoothstep(0.35, -0.15, reflDir.z);
            float roughFade = smoothstep(0.62, 0.20, roughness);
            res.confidence = saturate(edgeFade * backFade * roughFade);
        }
    }

    return res;
}

#endif
