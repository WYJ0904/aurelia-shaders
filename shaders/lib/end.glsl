#ifndef AURELIA_END_GLSL
#define AURELIA_END_GLSL

#include "/lib/common.glsl"

// =============================================================================
// Aurelia Shaders - Dedicated End Dimension Celestial Void, Nebula & Lighting
// =============================================================================

// Alien celestial key light direction (originating from the Void Eclipse high above)
const vec3 END_KEY_DIR = normalize(vec3(0.42, 0.72, -0.55));

// Deep-space cosmic void sky with Void Eclipse black hole, swirling nebula & starfield
vec3 evalEndSky(vec3 dirWorld, float timeSec, bool includeEclipse) {
    vec3 dir = normalize(dirWorld);

    // Abyssal deep cosmic void: true obsidian-indigo space with delicate violet horizon aurora!
    float horizonBand = exp(-abs(dir.y) * 5.8);
    vec3 deepAbyss    = vec3(0.0015, 0.0010, 0.0055);
    vec3 zenithVoid   = vec3(0.0040, 0.0025, 0.0140);
    vec3 horizonMist  = vec3(0.0280, 0.0130, 0.0560) * END_NEBULA_INTENSITY;

    vec3 sky = mix(deepAbyss, zenithVoid, smoothstep(-0.35, 0.55, dir.y));
    sky += horizonMist * horizonBand * 0.80;

    // Swirling cosmic nebula dust ribbons sculpted cleanly against deep dark space!
    float ang = timeSec * 0.012;
    mat2 rot = mat2(cos(ang), -sin(ang), sin(ang), cos(ang));
    vec3 nebDir = dir;
    nebDir.xz = rot * nebDir.xz;

    // Tilted galactic ring plane
    float planeDist = abs(dot(nebDir, normalize(vec3(0.32, 0.82, 0.47))));
    float bandMask = exp(-sqr(planeDist / 0.24));

    float n1 = fbm3D(nebDir * 3.8 + vec3(0.0, timeSec * 0.015, 0.0), 4);
    float n2 = fbm3D(nebDir * 7.2 - vec3(timeSec * 0.01, 0.0, timeSec * 0.012), 3);
    float wisps = pow(smoothstep(0.42, 0.82, n1), 1.6) * (0.45 + 0.55 * n2);

    vec3 nebViolet = vec3(0.095, 0.026, 0.200);
    vec3 nebCyan   = vec3(0.025, 0.095, 0.170);
    vec3 nebPink   = vec3(0.180, 0.042, 0.165);
    vec3 nebulaCol = mix(nebViolet, nebCyan, smoothstep(0.38, 0.72, n2));
    nebulaCol = mix(nebulaCol, nebPink, smoothstep(0.58, 0.86, n1));

    sky += nebulaCol * wisps * (0.28 + 1.15 * bandMask) * END_NEBULA_INTENSITY;

    if (includeEclipse) {
        // Sharp distant cosmic starfield (visible both above & below horizon in the void!)
        vec3 p = nebDir * 240.0;
        vec3 cell = floor(p);
        vec3 f = fract(p) - 0.5;
        float rnd = hash13(cell);
        if (rnd > 0.964) {
            vec3 jit = vec3(hash13(cell + 7.1), hash13(cell + 19.3), hash13(cell + 37.9)) - 0.5;
            float d = length(f - jit * 0.5);
            float sz = mix(0.05, 0.13, fract(rnd * 97.0));
            float s = smoothstep(sz, 0.0, d);
            float twinkle = 0.70 + 0.30 * sin(timeSec * (2.0 + fract(rnd * 41.0) * 3.5) + rnd * 80.0);
            vec3 starCol = mix(vec3(0.75, 0.72, 1.0), vec3(0.65, 0.95, 1.0), fract(rnd * 63.0));
            sky += starCol * s * s * twinkle * 2.2;
        }

        // Iconic End Void Eclipse (dark singularity orb surrounded by luminous violet-silver accretion corona!)
        float cosE = dot(dir, END_KEY_DIR);
        float angleE = acos(clamp(cosE, -1.0, 1.0));

        // Accretion corona ring
        float ring = exp(-sqr((angleE - 0.105) / 0.022)) * 4.5;
        float outerHalo = exp(-angleE * 3.8) * 0.95;

        // Subtle swirling plasma filaments around the eclipse ring
        vec3 tangent1 = normalize(cross(END_KEY_DIR, vec3(0.0, 1.0, 0.0)));
        vec3 tangent2 = cross(END_KEY_DIR, tangent1);
        float phi = atan(dot(dir, tangent2), dot(dir, tangent1));
        float swirl = 0.72 + 0.28 * sin(phi * 4.0 - timeSec * 0.8 + angleE * 18.0);

        vec3 coronaCol = mix(vec3(0.42, 0.16, 0.78), vec3(0.92, 0.76, 1.00), saturate(ring * 0.35));
        sky += coronaCol * (ring * swirl + outerHalo) * END_NEBULA_INTENSITY;

        // Pitch-black singularity event horizon core
        float coreMask = smoothstep(0.095, 0.072, angleE);
        sky = mix(sky, vec3(0.001, 0.0005, 0.003), coreMask);
    }

    return max(sky, vec3(0.0));
}

// End dimension directional + hemisphere ambient PBR lighting
vec3 evalEndDirectAndAmbient(
    vec3 worldPos,
    vec3 N,
    vec3 V,
    vec3 albedo,
    float roughness,
    float metallic,
    float f0Scalar,
    float ao,
    vec3 shadowVis
) {
    // Cool celestial lavender-silver key light from the Void Eclipse (eerie & crisp, not washed out!)
    vec3 keyColor = vec3(0.54, 0.44, 0.84) * 0.92;
    vec3 direct = evalDirectPBR(N, V, END_KEY_DIR, albedo, roughness, metallic, f0Scalar) * keyColor * shadowVis;

    // Subtle cool cyan counter-rim from opposite horizon for sleek dark obsidian silhouettes
    vec3 rimDir = normalize(vec3(-0.55, 0.35, 0.75));
    vec3 rimCol = vec3(0.14, 0.26, 0.44) * 0.34;
    vec3 rim = evalDirectPBR(N, V, rimDir, albedo, roughness, metallic, f0Scalar) * rimCol;

    // Deep cosmic hemisphere ambient (dark obsidian-violet shadows, crisp sculptural contrast)
    float up = saturate(N.y * 0.5 + 0.5);
    vec3 skyAmb   = vec3(0.055, 0.042, 0.105);
    vec3 abyssAmb = vec3(0.014, 0.009, 0.032);
    vec3 hemi = mix(abyssAmb, skyAmb, up);

    vec3 diffuseAmb = albedo * INV_PI * (1.0 - metallic) * hemi * 2.1;
    return direct + (rim + diffuseAmb) * mix(0.24, 1.0, ao);
}

#endif
