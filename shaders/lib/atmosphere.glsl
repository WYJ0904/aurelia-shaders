#ifndef AURELIA_ATMOSPHERE_GLSL
#define AURELIA_ATMOSPHERE_GLSL

#include "/lib/common.glsl"

// =============================================================================
// Aurelia Shaders - Physically Inspired Atmospheric Scattering (Overworld)
// =============================================================================

// Henyey-Greenstein phase function
float hgPhase(float cosTheta, float g) {
    float g2 = g * g;
    float denom = max(1.0 + g2 - 2.0 * g * cosTheta, 1e-4);
    return (1.0 - g2) / (4.0 * PI * pow(denom, 1.5));
}

// Compute daylight/twilight/night factors from world-space sun direction
void getTimeFactors(vec3 sunDir, out float dayFactor, out float sunsetFactor, out float nightFactor) {
    float elev = sunDir.y;
    dayFactor    = smoothstep(-0.04, 0.18, elev);
    sunsetFactor = exp(-sqr((elev - 0.03) / 0.13)) * smoothstep(-0.14, -0.02, elev);
    nightFactor  = smoothstep(0.06, -0.14, elev);
}

// Sun direct irradiance color (linear HDR)
vec3 getSunColor(vec3 sunDir, float rainStrength) {
    float elev = max(sunDir.y, 0.0);
    // Physical airmass attenuation (Kasten-Young approximation)
    float airmass = 1.0 / (elev + 0.15 * pow(elev * 90.0 + 3.885, -1.253));
    vec3 betaR = vec3(0.062, 0.145, 0.320);
    vec3 betaM = vec3(0.055);
    vec3 transmittance = exp(-(betaR + betaM) * min(airmass, 18.0));

    // Warm golden sunrise/sunset boost & crisp sunlit daylight
    vec3 sunCol = transmittance * vec3(1.22, 1.05, 0.90) * 7.2;
    float horizonFade = smoothstep(-0.02, 0.06, sunDir.y);
    sunCol *= horizonFade;
    // Rain/overcast softens direct sun significantly without crushing brightness
    sunCol *= mix(1.0, 0.18, rainStrength);
    return sunCol;
}

// Moon direct irradiance color (silvery cool blue-white, readable night lighting)
vec3 getMoonColor(vec3 moonDir, float rainStrength) {
    float horizonFade = smoothstep(-0.02, 0.10, moonDir.y);
    vec3 moonCol = vec3(0.32, 0.48, 0.78) * 0.42 * horizonFade;
    moonCol *= mix(1.0, 0.35, rainStrength);
    return moonCol;
}

// Procedural starfield + subtle Milky Way dust band for night sky
vec3 evalNightStars(vec3 dir, float timeSec, float nightFactor, float rainStrength) {
    if (nightFactor <= 0.01 || dir.y < 0.0 || rainStrength > 0.95) return vec3(0.0);

    // Slight rotation over time for living sky
    float ang = timeSec * 0.002;
    float c = cos(ang), s = sin(ang);
    vec3 rdir = vec3(dir.x * c - dir.z * s, dir.y, dir.x * s + dir.z * c);

    // Grid stars on projected sphere
    vec3 p = rdir * 260.0;
    vec3 cell = floor(p);
    vec3 f = fract(p) - 0.5;
    float rnd = hash13(cell);
    vec3 stars = vec3(0.0);
    if (rnd > 0.968) {
        vec3 jitter = vec3(hash13(cell + 11.3), hash13(cell + 27.1), hash13(cell + 43.7)) - 0.5;
        float dist = length(f - jitter * 0.55);
        float size = mix(0.05, 0.14, fract(rnd * 137.0));
        float spark = smoothstep(size, 0.0, dist);
        float twinkle = 0.72 + 0.28 * sin(timeSec * (2.5 + fract(rnd * 53.0) * 4.0) + rnd * 100.0);
        // Star color temperature variation (blue-white, white, warm amber)
        vec3 starTint = mix(vec3(0.75, 0.86, 1.0), vec3(1.0, 0.86, 0.68), fract(rnd * 91.0));
        stars = starTint * spark * spark * twinkle * 2.4;
    }

    // Subtle Milky Way galactic band
    float bandPlane = abs(dot(rdir, normalize(vec3(0.45, 0.65, -0.61))));
    float milkyMask = exp(-sqr(bandPlane / 0.22));
    float dust = fbm3D(rdir * 5.5, 3);
    vec3 milkyWay = vec3(0.06, 0.09, 0.16) * milkyMask * smoothstep(0.32, 0.78, dust) * 0.65;

    float horizonMask = smoothstep(0.02, 0.26, dir.y);
    return (stars + milkyWay) * nightFactor * horizonMask * (1.0 - rainStrength);
}

// Physically inspired Rayleigh + Mie sky radiance (used by Skybox, Reflections, Fog & Ambient)
vec3 evalOverworldSky(vec3 dir, vec3 sunDir, vec3 moonDir, float rainStrength, float timeSec, bool includeCelestials) {
    dir = normalize(dir);
    float dayFactor, sunsetFactor, nightFactor;
    getTimeFactors(sunDir, dayFactor, sunsetFactor, nightFactor);

    float y = max(dir.y, 0.001);
    float opticalDepth = 1.0 / (y + 0.16);
    float cosSun  = dot(dir, sunDir);
    float cosMoon = dot(dir, moonDir);

    // Rayleigh zenith-to-horizon scattering gradient (rich azure day, dramatic fiery sunset, deep indigo night)
    vec3 zenithDay    = vec3(0.032, 0.135, 0.560);
    vec3 horizonDay   = vec3(0.280, 0.540, 0.860);
    vec3 zenithSunset = vec3(0.065, 0.095, 0.300);
    vec3 horizonSunset= vec3(1.250, 0.380, 0.120);
    vec3 zenithNight  = vec3(0.006, 0.011, 0.032);
    vec3 horizonNight = vec3(0.020, 0.036, 0.078);

    vec3 zenithCol  = zenithNight  * nightFactor + zenithDay  * dayFactor;
    vec3 horizonCol = horizonNight * nightFactor + horizonDay * dayFactor;

    zenithCol  = mix(zenithCol,  zenithSunset,  sunsetFactor * 0.80);
    horizonCol = mix(horizonCol, horizonSunset, sunsetFactor * 0.94);

    float horizonCurve = exp(-y * 4.6);
    vec3 rayleigh = mix(zenithCol, horizonCol, horizonCurve);

    // Mie forward scattering solar aureole & fiery sunset glow
    float miePhase = hgPhase(cosSun, 0.78);
    float mieWide  = hgPhase(cosSun, 0.32);
    vec3 sunTint   = mix(vec3(1.05, 0.92, 0.75), vec3(1.30, 0.42, 0.11), sunsetFactor);
    vec3 mie = sunTint * (miePhase * 0.38 + mieWide * 0.20) * (dayFactor + sunsetFactor * 1.65) * (0.42 + 0.58 * horizonCurve);

    // Subtle moon halo at night
    float moonHalo = hgPhase(cosMoon, 0.72) * 0.12 * nightFactor * smoothstep(-0.05, 0.10, moonDir.y);
    vec3 moonScatter = vec3(0.32, 0.48, 0.80) * moonHalo;

    // Ground hemisphere reflection below horizon
    vec3 sky = rayleigh + mie + moonScatter;
    if (dir.y < 0.0) {
        vec3 groundBounce = mix(horizonCol * 0.35, vec3(0.015, 0.02, 0.03), saturate(-dir.y * 3.0));
        sky = mix(horizonCol * 0.75, groundBounce, smoothstep(0.0, -0.25, dir.y));
    }

    // Rain & storm overcast atmosphere
    vec3 stormZenith  = mix(vec3(0.015, 0.020, 0.032), vec3(0.16, 0.19, 0.23), dayFactor);
    vec3 stormHorizon = mix(vec3(0.025, 0.032, 0.048), vec3(0.28, 0.32, 0.37), dayFactor);
    vec3 stormSky = mix(stormZenith, stormHorizon, horizonCurve);
    sky = mix(sky, stormSky, rainStrength * 0.88);

    // Stars, Sun Disk & Moon Disk (optional so diffuse ambient doesn't spike)
    if (includeCelestials) {
        sky += evalNightStars(dir, timeSec, nightFactor, rainStrength);

        // Crisp glowing solar disk
        float sunDisk = smoothstep(0.99915, 0.99965, cosSun);
        float sunCorona = pow(saturate(cosSun), 96.0) * 0.45;
        sky += sunTint * (sunDisk * 18.0 + sunCorona) * smoothstep(-0.04, 0.04, sunDir.y) * (1.0 - rainStrength * 0.92);

        // Crisp luminous moon disk with subtle mare shading
        float moonDisk = smoothstep(0.99925, 0.99960, cosMoon);
        if (moonDisk > 0.001) {
            float mare = 0.78 + 0.22 * fbm3D(dir * 45.0, 2);
            sky += vec3(0.88, 0.93, 1.0) * moonDisk * mare * 5.5 * smoothstep(-0.04, 0.05, moonDir.y) * (1.0 - rainStrength * 0.92);
        }
    }

    return max(sky, vec3(0.0));
}

// Hemisphere ambient colors for Overworld indirect diffuse & specular IBL
void getOverworldAmbient(vec3 sunDir, vec3 moonDir, float rainStrength, out vec3 skyAmbient, out vec3 groundAmbient) {
    vec3 zenith  = evalOverworldSky(vec3(0.0, 1.0, 0.0), sunDir, moonDir, rainStrength, 0.0, false);
    vec3 horizon = evalOverworldSky(normalize(vec3(sunDir.x, 0.12, sunDir.z)), sunDir, moonDir, rainStrength, 0.0, false);
    skyAmbient    = mix(zenith, horizon, 0.42) * 0.95;
    groundAmbient = mix(horizon * 0.28, vec3(0.035, 0.045, 0.055), 0.35);
}

#endif
