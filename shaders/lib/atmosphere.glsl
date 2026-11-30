// Sky model: single scattering through a Rayleigh + Mie atmosphere around a spherical planet (units: km).
// The prepare pass bakes it into a small sky lookup table and the frame's light colours (colortex7), everything else
// reads those, so the march runs for a few thousand pixels per frame only.

const float PLANET_RADIUS = 6371.0;
const float ATMOSPHERE_RADIUS = 6471.0;
const float RAYLEIGH_HEIGHT = 8.0;
const float MIE_HEIGHT = 1.2;
const vec3 RAYLEIGH_BETA = vec3(5.8e-3, 13.5e-3, 33.1e-3);
const float MIE_BETA = 9e-3;
const float MIE_G = 0.8;
// Ozone absorbs mostly green-orange light; it keeps twilight skies blue instead of grey-green. Expressed per unit of
// Rayleigh optical depth, since both follow the air column.
const vec3 OZONE_PER_RAYLEIGH = vec3(1.2e-3, 3.5e-3, 0.16e-3) / RAYLEIGH_HEIGHT * 8.0;

const float SUN_ILLUMINANCE = 10.0;
const float MOON_ILLUMINANCE = 0.5;
// Single scattering alone leaves the sky too dim next to sunlit ground; this stands in for multiple scattering.
const float SKY_RADIANCE_SCALE = 1.8;
const vec3 MOON_TINT = vec3(0.78, 0.85, 1.0);

// Moon brightness by phase (0 = full moon ... 4 = new moon).
float moonPhaseLight() {
    float lit = abs(float(moonPhase) - 4.0) / 4.0;
    return mix(0.15, 1.0, lit);
}

// Rain fills the air with droplets: a little more Mie haze in what is left of the clear sky (the overcast model
// below takes over the sky itself).
float hazeFactor() {
    return 1.0 + overcast() * 2.0;
}

float rayleighPhase(float mu) {
    return 3.0 / (16.0 * PI) * (1.0 + mu * mu);
}

float miePhase(float mu, float g) {
    float g2 = g * g;
    return 3.0 / (8.0 * PI) * ((1.0 - g2) * (1.0 + mu * mu)) / ((2.0 + g2) * pow(1.0 + g2 - 2.0 * g * mu, 1.5));
}

// Relative optical air mass for a ray leaving the ground at the given zenith cosine (Kasten & Young).
float airMass(float cosZenith) {
    float z = degrees(acos(clamp(cosZenith, -1.0, 1.0)));
    return 1.0 / (max(cosZenith, 0.0) + 0.50572 * pow(max(96.07995 - z, 0.5), -1.6364));
}

vec2 raySphere(vec3 origin, vec3 dir, float radius) {
    float b = dot(origin, dir);
    float c = dot(origin, origin) - radius * radius;
    float d = b * b - c;
    if (d < 0.0) {
        return vec2(-1.0);
    }
    d = sqrt(d);
    return vec2(-b - d, -b + d);
}

// Light of a body (sun or moon) that reaches the ground through the atmosphere.
vec3 directTransmittance(float cosZenith) {
    float m = airMass(cosZenith);
    vec3 tau = (RAYLEIGH_BETA + OZONE_PER_RAYLEIGH) * RAYLEIGH_HEIGHT + MIE_BETA * 1.11 * MIE_HEIGHT * hazeFactor();
    return exp(-tau * m) * smoothstep(-0.04, 0.06, cosZenith);
}

// The eye adapts to the colour of the light it is in: a low sun looks golden rather than deep red, a midday sun
// close to white. Softens the hue of a transmittance, keeps its luminance.
vec3 adaptedTint(vec3 transmittance, float exponent) {
    float m = max(max(transmittance.r, transmittance.g), max(transmittance.b, 1e-6));
    vec3 c = pow(transmittance / m, vec3(exponent));
    return c * (luminance(transmittance) / max(luminance(c), 1e-6));
}

// The sun's light and disc: a sunny, barely warm white by day, but the last few degrees above the horizon keep a real orange (softened
// all the way down, the setting sun lit the land a pale lemon yellow).
vec3 sunTint(vec3 transmittance, float sunY) {
    return adaptedTint(transmittance, mix(0.45, 0.9, smoothstep(0.3, 0.05, sunY)));
}

// Share of a light body's direct light while it is up. Zero at the horizon: Iris switches the shadow light between
// sun and moon there, and neither may light the world from the other's direction.
float aboveHorizon(float cosZenith) {
    return smoothstep(0.0, 0.07, cosZenith);
}

// Light scattered towards the viewer along dir by one light body of the given illuminance.
vec3 scatterAlong(vec3 dir, vec3 lightDir, vec3 illuminance, int steps) {
    vec3 origin = vec3(0.0, PLANET_RADIUS + 0.3, 0.0);
    dir.y = max(dir.y, 0.0);
    dir = normalize(dir);

    float tMax = raySphere(origin, dir, ATMOSPHERE_RADIUS).y;
    float mu = dot(dir, lightDir);
    float haze = hazeFactor();
    float phaseR = rayleighPhase(mu);
    // Around a low sun (about 2 to 25 degrees up) the haze's glow is held back and kept closer to the disc: at full
    // strength it covered half the sky and the land below in a creamy white veil, where golden hour has a golden
    // glow around the sun and blue sky above it. Sunset itself keeps all of it.
    float lowSun = smoothstep(-0.02, 0.06, lightDir.y) * (1.0 - smoothstep(0.2, 0.45, lightDir.y));
    float phaseM = miePhase(mu, mix(MIE_G, 0.86, lowSun) * (1.0 - 0.45 * overcast())) * (1.0 - 0.45 * lowSun);

    vec3 result = vec3(0.0);
    vec2 viewDepth = vec2(0.0);
    float prevT = 0.0;
    for (int i = 0; i < steps; i++) {
        float f = (float(i) + 1.0) / float(steps);
        float t = tMax * f * f;
        float dt = t - prevT;
        float tMid = prevT + dt * 0.5;
        prevT = t;

        vec3 p = origin + dir * tMid;
        float r = length(p);
        float h = max(r - PLANET_RADIUS, 0.0);
        vec2 density = exp(-h / vec2(RAYLEIGH_HEIGHT, MIE_HEIGHT));
        viewDepth += density * dt;

        // Planet shadow: the light ray from this point hits the ground.
        float cosLight = dot(p / r, lightDir);
        float horizonCos = -sqrt(max(1.0 - sqr(PLANET_RADIUS / r), 0.0));
        float lit = smoothstep(horizonCos - 0.01, horizonCos + 0.03, cosLight);
        if (lit <= 0.0) {
            continue;
        }

        vec2 lightDepth = density * vec2(RAYLEIGH_HEIGHT, MIE_HEIGHT) * airMass(cosLight);
        vec2 depth = viewDepth + lightDepth;
        vec3 transmittance = exp(-((RAYLEIGH_BETA + OZONE_PER_RAYLEIGH) * depth.x + MIE_BETA * 1.11 * haze * depth.y));
        result += (RAYLEIGH_BETA * density.x * phaseR + MIE_BETA * haze * density.y * phaseM) * transmittance * dt * lit;
    }
    return result * illuminance;
}

// --- Weather ----------------------------------------------------------------------------------------------------

// Brightness of a vanilla lightning bolt's flash right now (0 without one): a bolt flickers in a few strokes. One value
// per frame, the same for every pixel.
float lightningFlash() {
    if (lightningBoltPosition.w < 0.5) {
        return 0.0;
    }
    float stroke = hash12(vec2(floor(frameTimeCounter * 14.0), 7.0));
    return 0.35 + 0.65 * step(0.45, stroke);
}

const vec3 FLASH_TINT = vec3(0.8, 0.86, 1.0);

// Every flash in the sky: vanilla bolts, and with Petrichor its strikes and the distant flashes inside the clouds.
float skyFlash() {
    return max(lightningFlash(), modFlash());
}

// Sky radiance a flash adds to the cloud deck (zenith value; it follows the overcast shape). The ambient light comes
// from the sky, so the whole land lights up with it.
vec3 flashSkyRadiance() {
    return FLASH_TINT * skyFlash() * 0.9 * rainStrength;
}

// Overcast sky: brightness relative to the zenith value. Rain: a softened CIE overcast sky (the horizon darker than
// the zenith, never a glowing band). Thunderstorm: dark down to the horizon, so the distance disappears into a dark
// haze rather than a white one. Blizzard: the same brightness everywhere, a white-out. All scaled to the same
// cos-weighted mean (0.818), so they light the ground the same.
float overcastShape(float elevation) {
    float e = saturate(elevation);
    float rain = (1.0 + 1.2 * e) / 2.2;
    // cos-weighted mean of (1 - e)^2 is 1/6: 0.9 - 0.35 / 6 = 0.842.
    float storm = (0.9 - 0.35 * sqr(1.0 - e)) * (0.818 / 0.842);
    float shape = mix(rain, storm, stormDarkness());
    return mix(shape, 0.818, blizzard());
}

// cos-weighted mean of overcastShape over the sky, x the ambient's multiple scattering factor (1.4) x pi.
const float OVERCAST_IRRADIANCE = 1.4 * PI * 0.818;

// All light that sun and moon would bring to the ground on a clear day (direct + sky, lux-like units, fitted to
// the clear-sky values of this atmosphere). An overcast deck spreads a share of it evenly over the sky.
float clearDaylight(vec3 sunDir) {
    float sunY = sunDir.y;
    float day = luminance(SUN_ILLUMINANCE * exp(-((RAYLEIGH_BETA + OZONE_PER_RAYLEIGH) * RAYLEIGH_HEIGHT
            + MIE_BETA * 1.11 * MIE_HEIGHT) * airMass(sunY))) * max(sunY, 0.0)
            + 1.1 * smoothstep(-0.12, 0.35, sunY);
    float night = MOON_ILLUMINANCE * moonPhaseLight() * (0.3 * max(-sunY, 0.0) + 0.04) * smoothstep(0.05, -0.1, sunY);
    return day + night;
}

// Zenith radiance of the overcast deck: rain lets about a fifth of the daylight through (a drizzle's thin deck a third,
// a downpour's an eighth), a thunderstorm about a twentieth. Snow clouds are thinner and the white ground lights them
// from below: a snowy sky stays bright and neutral white, in a blizzard too.
vec3 overcastZenith(vec3 sunDir) {
    float rainDeck = min(0.2 * pow(rainHeaviness(), -0.7), 0.33);
    float through = mix(mix(rainDeck, 0.045, stormDarkness()), 0.3, snowWeather);
    vec3 tint = mix(vec3(0.93, 0.97, 1.05), vec3(0.78, 0.85, 1.0), stormDarkness());
    tint = mix(tint, vec3(0.97, 0.99, 1.03), snowWeather);
    return tint * clearDaylight(sunDir) * through / OVERCAST_IRRADIANCE + flashSkyRadiance();
}

// Hue of sunlight that has crossed the air at elevation sine y (brightest channel 1): white high up, golden, then
// orange and red towards the horizon; softened like adaptedTint.
vec3 lowSunHue(float y) {
    vec3 t = exp(-((RAYLEIGH_BETA + OZONE_PER_RAYLEIGH) * RAYLEIGH_HEIGHT + MIE_BETA * 1.11 * MIE_HEIGHT) * airMass(max(y, 0.0)));
    return pow(t / max(max(t.r, t.g), max(t.b, 1e-6)), vec3(0.5));
}

// How much of the sunset / twilight look there is: strongest with the sun right at the horizon, gone once it is about
// 9 degrees up (higher, it only tinted the whole morning lemon yellow) or 11 degrees down.
float twilightAmount(float sunY) {
    return smoothstep(-0.2, -0.03, sunY) * (1.0 - smoothstep(0.02, 0.16, sunY));
}

// --- Sunrise and sunset ---------------------------------------------------------------------------------------
// Designed, not simulated (2.2.0, rebuilt from scratch): the physical model only ever gave a coloured band along the
// horizon under a grey sky, and adjusting it band by band looked patchy. At the best real sunsets the whole sky and
// every cloud change colour, so from 8 degrees above the horizon to 9 below the sky is drawn from a palette of the
// whole dome, set in display colours for six sun heights and turned into light for the exposure the game applies
// there (tools/preview/twilight_preview.py shows the result on screen). Seven points per sun height: the horizon
// under the sun, the glow over it, the sky between it and the zenith, the zenith, the sky away from the sun, the rose
// belt over the Earth's shadow and the horizon opposite the sun. Two palettes, mixed by SUNSET_VIVIDNESS: a natural
// clear sunset (gold, orange, a pink belt, blue above) and a tropical coastal one (hot orange melting into pink and
// magenta, violet, a deep blue-violet sky). Clouds get their own colours: gold and orange towards the sun, pink and
// magenta elsewhere, violet in shade.
const float TWILIGHT_SUN[6] = float[](10.0, 4.0, 1.0, -2.0, -5.0, -9.0);
const vec3 TWILIGHT_TROPICAL[42] = vec3[](
    vec3(0.47307, 0.26285, 0.11387), vec3(0.50740, 0.32183, 0.19868), vec3(0.47682, 0.25755, 0.24597),
    vec3(0.08643, 0.14474, 0.33848), vec3(0.22208, 0.20416, 0.37089), vec3(0.47436, 0.28968, 0.33237),
    vec3(0.52672, 0.34576, 0.31564), vec3(0.36142, 0.11746, 0.03234), vec3(0.36319, 0.12088, 0.06857),
    vec3(0.35876, 0.09491, 0.13887), vec3(0.09728, 0.08010, 0.26148), vec3(0.28608, 0.11925, 0.24208),
    vec3(0.36653, 0.12178, 0.17851), vec3(0.38192, 0.16522, 0.17721), vec3(0.21601, 0.04918, 0.01431),
    vec3(0.21689, 0.05467, 0.03588), vec3(0.21613, 0.04380, 0.08151), vec3(0.05307, 0.03523, 0.13883),
    vec3(0.16300, 0.05012, 0.12487), vec3(0.21812, 0.05611, 0.09455), vec3(0.22353, 0.07774, 0.09007),
    vec3(0.21654, 0.05371, 0.01891), vec3(0.22452, 0.08592, 0.03905), vec3(0.18190, 0.04710, 0.07138),
    vec3(0.02213, 0.03210, 0.10733), vec3(0.10920, 0.04185, 0.11596), vec3(0.21896, 0.05986, 0.09762),
    vec3(0.04552, 0.03909, 0.09749), vec3(0.20679, 0.03890, 0.01675), vec3(0.18581, 0.04542, 0.02882),
    vec3(0.10717, 0.02433, 0.06781), vec3(0.01510, 0.01360, 0.06499), vec3(0.05009, 0.02443, 0.07731),
    vec3(0.08198, 0.03169, 0.07385), vec3(0.01832, 0.01854, 0.05291), vec3(0.08561, 0.01551, 0.01220),
    vec3(0.05638, 0.01561, 0.02358), vec3(0.03430, 0.01342, 0.04790), vec3(0.00635, 0.00767, 0.02769),
    vec3(0.01375, 0.01227, 0.03782), vec3(0.01634, 0.01225, 0.03473), vec3(0.00874, 0.01027, 0.02925));
const vec3 TWILIGHT_NATURAL[42] = vec3[](
    vec3(0.49192, 0.29775, 0.14365), vec3(0.52395, 0.35207, 0.20094), vec3(0.51400, 0.47686, 0.44665),
    vec3(0.06711, 0.14437, 0.33095), vec3(0.15607, 0.23882, 0.39201), vec3(0.38767, 0.39231, 0.42900),
    vec3(0.47821, 0.43393, 0.38830), vec3(0.37482, 0.15910, 0.05194), vec3(0.40226, 0.21939, 0.09597),
    vec3(0.39712, 0.20350, 0.14552), vec3(0.04585, 0.10725, 0.26583), vec3(0.15781, 0.19373, 0.29937),
    vec3(0.34996, 0.24813, 0.23694), vec3(0.40989, 0.29907, 0.24327), vec3(0.21816, 0.06370, 0.01977),
    vec3(0.23010, 0.10165, 0.03872), vec3(0.21526, 0.08471, 0.07254), vec3(0.02533, 0.05332, 0.14957),
    vec3(0.09969, 0.09604, 0.14746), vec3(0.21232, 0.11427, 0.11695), vec3(0.20307, 0.11675, 0.10599),
    vec3(0.21824, 0.06374, 0.02311), vec3(0.23009, 0.10092, 0.04589), vec3(0.16000, 0.08511, 0.10366),
    vec3(0.02118, 0.03559, 0.11448), vec3(0.07450, 0.07149, 0.12762), vec3(0.17961, 0.08354, 0.10429),
    vec3(0.03729, 0.04452, 0.08950), vec3(0.18239, 0.03593, 0.01799), vec3(0.13919, 0.04189, 0.03416),
    vec3(0.06847, 0.04435, 0.08368), vec3(0.01173, 0.02032, 0.07255), vec3(0.03513, 0.03555, 0.07997),
    vec3(0.05147, 0.04171, 0.07796), vec3(0.01560, 0.02038, 0.05255), vec3(0.07370, 0.01972, 0.01360),
    vec3(0.04429, 0.02000, 0.02567), vec3(0.02203, 0.02028, 0.04697), vec3(0.00576, 0.00894, 0.03266),
    vec3(0.01202, 0.01461, 0.03871), vec3(0.01208, 0.01385, 0.03463), vec3(0.00806, 0.01098, 0.03041));
const vec3 TWILIGHT_DAWN[42] = vec3[](
    vec3(0.52395, 0.35207, 0.20094), vec3(0.56088, 0.40900, 0.28553), vec3(0.57801, 0.42379, 0.43373),
    vec3(0.08067, 0.16657, 0.37100), vec3(0.21933, 0.29370, 0.44605), vec3(0.48494, 0.41203, 0.50226),
    vec3(0.55281, 0.49128, 0.54856), vec3(0.38073, 0.17321, 0.06622), vec3(0.39483, 0.20103, 0.11962),
    vec3(0.38046, 0.16193, 0.17364), vec3(0.07115, 0.11382, 0.28982), vec3(0.23261, 0.19992, 0.33633),
    vec3(0.40928, 0.21605, 0.27734), vec3(0.45156, 0.29092, 0.33292), vec3(0.22001, 0.07152, 0.02500),
    vec3(0.22451, 0.08463, 0.05172), vec3(0.22111, 0.06892, 0.09482), vec3(0.03745, 0.05490, 0.16279),
    vec3(0.13070, 0.08987, 0.17385), vec3(0.23029, 0.09270, 0.13437), vec3(0.24997, 0.13351, 0.16812),
    vec3(0.22058, 0.07336, 0.02958), vec3(0.23066, 0.10120, 0.05808), vec3(0.18886, 0.06832, 0.09512),
    vec3(0.02119, 0.03677, 0.11988), vec3(0.08909, 0.06037, 0.13370), vec3(0.22162, 0.08347, 0.12913),
    vec3(0.05112, 0.05019, 0.11403), vec3(0.21666, 0.05388, 0.02645), vec3(0.18247, 0.05821, 0.04343),
    vec3(0.09927, 0.04033, 0.08109), vec3(0.01247, 0.01849, 0.07785), vec3(0.04035, 0.03306, 0.09191),
    vec3(0.07853, 0.04161, 0.09300), vec3(0.01979, 0.02301, 0.06417), vec3(0.08970, 0.02238, 0.01837),
    vec3(0.05459, 0.02165, 0.03350), vec3(0.02960, 0.01919, 0.05510), vec3(0.00577, 0.00829, 0.03151),
    vec3(0.01204, 0.01380, 0.04202), vec3(0.01529, 0.01375, 0.03867), vec3(0.00805, 0.01097, 0.03175));
const vec3 TWILIGHT_CLOUDS[18] = vec3[](
    vec3(0.52741, 0.35435, 0.24119), vec3(0.52694, 0.33993, 0.37885), vec3(0.20804, 0.19100, 0.31290),
    vec3(0.37044, 0.14319, 0.08618), vec3(0.36795, 0.12485, 0.19445), vec3(0.13891, 0.09620, 0.20951),
    vec3(0.21789, 0.06071, 0.03544), vec3(0.21702, 0.04916, 0.10004), vec3(0.05488, 0.03526, 0.10835),
    vec3(0.22027, 0.07165, 0.03451), vec3(0.21721, 0.05129, 0.09100), vec3(0.04018, 0.03541, 0.09626),
    vec3(0.18651, 0.03251, 0.03327), vec3(0.12004, 0.02642, 0.07319), vec3(0.02223, 0.01759, 0.05283),
    vec3(0.03649, 0.01202, 0.02141), vec3(0.01935, 0.01077, 0.03215), vec3(0.00819, 0.00829, 0.02608));

// How much of the sky the twilight palette draws (the physical model the rest): all of it from 8 degrees above the
// horizon to 9 below, handing over smoothly by 14 above and 14 below.
float twilightShare(float sunY) {
    float deg = degrees(asin(clamp(sunY, -1.0, 1.0)));
    // A morning hands over to the day more slowly: from the pastel dawn to the plain blue of the day in 6 degrees of
    // sun the sky changed too fast.
    return smoothstep(mix(14.0, 18.0, morning()), 8.0, deg) * smoothstep(-14.0, -9.0, deg);
}

// The palette row at or above the sun's height and the blend towards the next one down.
void twilightKeys(float sunY, out int k, out float f) {
    float deg = clamp(degrees(asin(clamp(sunY, -1.0, 1.0))), -9.0, 10.0);
    k = 0;
    for (int i = 1; i < 5; i++) {
        if (deg < TWILIGHT_SUN[i]) {
            k = i;
        }
    }
    f = saturate((TWILIGHT_SUN[k] - deg) / (TWILIGHT_SUN[k] - TWILIGHT_SUN[k + 1]));
}

// One palette point at the sun's height, natural to tropical by the vividness (above 1 the tropical colours go
// further).
// Mornings have a palette of their own at the vivid end (fresher and more pastel than the evening); the natural end
// is the evening's, rosier, so every dawn starts pink.
vec3 twilightPoint(int i, int k, float f, float vivid) {
    vec3 natural = mix(TWILIGHT_NATURAL[k * 7 + i], TWILIGHT_NATURAL[k * 7 + 7 + i], f);
    vec3 tropical = mix(TWILIGHT_TROPICAL[k * 7 + i], TWILIGHT_TROPICAL[k * 7 + 7 + i], f);
    vec3 dawn = mix(TWILIGHT_DAWN[k * 7 + i], TWILIGHT_DAWN[k * 7 + 7 + i], f);
    if (i != 0 && i != 3) {
        vec3 rose = vec3(1.0, 0.9, 1.08) / luminance(vec3(1.0, 0.9, 1.08));
        natural *= mix(vec3(1.0), rose, 0.8 * morning());
    }
    return max(mix(natural, mix(tropical, dawn, morning()), vivid), 0.0);
}

// Sky radiance of sunrise and sunset in direction dir (world space, up is +y; below the horizon the horizon's).
vec3 twilightPalette(vec3 dir, vec3 sunDir) {
    int k;
    float f;
    twilightKeys(sunDir.y, k, f);
    float vivid = sunsetVividness();
    vec3 horizonToward = twilightPoint(0, k, f, vivid);
    vec3 glow = twilightPoint(1, k, f, vivid);
    vec3 midToward = twilightPoint(2, k, f, vivid);
    vec3 zenith = twilightPoint(3, k, f, vivid);
    vec3 midAway = twilightPoint(4, k, f, vivid);
    vec3 belt = twilightPoint(5, k, f, vivid);
    vec3 horizonAway = twilightPoint(6, k, f, vivid);

    float la = length(dir.xz);
    float lb = length(sunDir.xz);
    // Clamped: straight opposite the sun rounding put it a hair below 0, and pow() of it gave NaN - a black column
    // of sky (and of fogged land) opposite the sun.
    float toward = (la > 1e-4 && lb > 1e-4) ? saturate(0.5 + 0.5 * dot(dir.xz / la, sunDir.xz / lb)) : 0.5;
    float e = max(dir.y, 0.0);
    // The Earth's shadow rises opposite the sun as it sinks (none while the sun is up).
    float shadowTop = max(-sunDir.y, 0.0) * 1.1;
    // Towards the sun: the hot horizon, the glow over it, the sky above, the zenith. The gold stays a low band right
    // over the sun and the sky above it is pink while the sun is still up, so the pink sky and the sun are seen
    // together; the bands end low enough that the sky in view runs through all of them, from orange through pink and
    // lilac to blue (spread up to the zenith, the whole view was one pink).
    // Mornings blend the bands over more of the sky, a softer and clearer gradient than the evening's.
    float m = morning();
    vec3 towardSky = mix(horizonToward, glow, smoothstep(0.0, mix(0.05, 0.08, m), e));
    towardSky = mix(towardSky, midToward, smoothstep(mix(0.05, 0.03, m), mix(0.18, 0.26, m), e));
    towardSky = mix(towardSky, zenith, smoothstep(mix(0.2, 0.14, m), mix(0.62, 0.75, m), e));
    // Away from it: the shadow at the horizon, the belt over it, the sky above, the zenith.
    vec3 awaySky = mix(horizonAway, belt, smoothstep(shadowTop * 0.6, shadowTop + mix(0.04, 0.07, m), e));
    awaySky = mix(awaySky, midAway, smoothstep(shadowTop + mix(0.05, 0.03, m), shadowTop + mix(0.18, 0.26, m), e));
    awaySky = mix(awaySky, zenith, smoothstep(mix(0.2, 0.14, m), mix(0.6, 0.75, m), e));
    // The hot horizon spreads well to the sides of the sun, the sky above blends more evenly.
    float side = mix(pow(toward, 2.2), pow(toward, 1.4), smoothstep(0.05, 0.3, e));
    vec3 sky = mix(awaySky, towardSky, side);
    // A soft, warm bloom right around the sun while it is near the horizon.
    float angle = acos(clamp(dot(normalize(vec3(dir.x, e, dir.z) + vec3(0.0, 1e-5, 0.0)), sunDir), -1.0, 1.0));
    return sky + glow * 0.3 * exp(-angle / 0.12) * smoothstep(-0.06, 0.0, sunDir.y);
}

// Light of the clouds at sunrise and sunset, seen in direction dir: their lit faces (towards the sun, and their bases
// once the sun is down) and their shaded ones.
void twilightCloudColors(vec3 dir, vec3 sunDir, out vec3 lit, out vec3 shade) {
    int k;
    float f;
    twilightKeys(sunDir.y, k, f);
    float vivid = sunsetVividness();
    float la = length(dir.xz);
    float lb = length(sunDir.xz);
    // Clamped: straight opposite the sun rounding put it a hair below 0, and pow() of it gave NaN - a black column
    // of sky (and of fogged land) opposite the sun.
    float toward = (la > 1e-4 && lb > 1e-4) ? saturate(0.5 + 0.5 * dot(dir.xz / la, sunDir.xz / lb)) : 0.5;
    vec3 litToward = mix(TWILIGHT_CLOUDS[k * 3], TWILIGHT_CLOUDS[k * 3 + 3], f);
    vec3 litAway = mix(TWILIGHT_CLOUDS[k * 3 + 1], TWILIGHT_CLOUDS[k * 3 + 4], f);
    shade = mix(TWILIGHT_CLOUDS[k * 3 + 2], TWILIGHT_CLOUDS[k * 3 + 5], f);
    lit = mix(litAway, litToward, pow(toward, 1.5));
    // Natural sunsets: the same light, less saturated.
    float colour = mix(0.55, 1.0, min(vivid, 1.0)) + 0.3 * max(vivid - 1.0, 0.0);
    lit = max(mix(vec3(luminance(lit)), lit, colour), 0.0);
    shade = max(mix(vec3(luminance(shade)), shade, colour), 0.0);
    vec3 rose = vec3(1.0, 0.9, 1.08) / luminance(vec3(1.0, 0.9, 1.08));
    // Lit clouds glow brighter than the sky behind them (as bright, they read as grey patches on it).
    lit *= mix(vec3(1.0), rose, 0.6 * morning()) * 1.4;
}

// Full sky radiance (sun + moon scattering + the night air's own glow), in world space directions; rain blends in the overcast
// deck.
vec3 skyRadiance(vec3 dir, vec3 sunDir, int steps) {
    vec3 sky = scatterAlong(dir, sunDir, vec3(SUN_ILLUMINANCE), steps);
    // The moon lights the land, but the sky around it stays a deep, dark blue: with its full share the night sky came
    // out a light grey-blue, brighter than a vanilla dusk.
    // Moonlit air is a cool silver blue: single scattering turned it brown and orange around a low moon.
    vec3 moonSky = scatterAlong(dir, -sunDir, MOON_TINT * MOON_ILLUMINANCE * moonPhaseLight(), steps / 2 + 1) * 0.35;
    sky += mix(vec3(luminance(moonSky)) * vec3(0.82, 0.94, 1.18), moonSky, 0.35);
    // The night sky itself: deep blue overhead, lighter and clearer towards the horizon, where the eye looks through
    // more of the faintly glowing air. Designed on screen at the night exposure (2.4): (12, 19, 42) overhead,
    // (30, 44, 76) at the horizon; the flat grey-blue it replaces read as an overcast evening.
    vec3 nightAir = mix(vec3(0.0068, 0.0117, 0.029), vec3(0.0025, 0.0041, 0.0125), sqrt(saturate(dir.y)));
    vec3 airglow = mix(vec3(0.0016, 0.0022, 0.0038) * (1.0 + 2.0 * saturate(dir.y)), nightAir,
            smoothstep(-0.05, -0.25, sunDir.y));
    sky *= SKY_RADIANCE_SCALE;
    float twilightNow = twilightAmount(sunDir.y);
    // Near the horizon the light has crossed so much air that it was scattered many times over and comes out pale,
    // close to white. Single scattering alone reddens it there: a thin brownish band along the horizon by day and
    // night. Sunset keeps its own colours.
    float horizon = exp(-max(dir.y, 0.0) / 0.04) * (1.0 - twilightNow);
    sky = mix(sky, vec3(luminance(sky)) * vec3(0.97, 1.0, 1.04), horizon * 0.6);
    // The low sun's light reaches the sky through the dusty lower air: richer colour than the clean model gives. By
    // day a touch more blue than the model as well: next to vanilla's deep blue it looked washed out.
    sky = max(mix(vec3(luminance(sky)), sky, 1.12 + 0.2 * twilightNow), 0.0);
    sky += airglow;
    float share = twilightShare(sunDir.y);
    if (share > 0.0) {
        sky = mix(sky, twilightPalette(dir, sunDir) + airglow, share);
    }
    float cover = overcast();
    if (cover > 0.0) {
        // Below the horizon (reflections, fog looking down) the deck's light is what the ground bounces back.
        float shape = dir.y >= 0.0 ? overcastShape(dir.y) : overcastShape(0.0) * 0.8;
        vec3 deck = overcastZenith(sunDir) * shape + airglow;
        sky = mix(sky, deck, cover);
    }
    return sky;
}

// --- Sky lookup table in colortex7 -----------------------------------------------------------------------------
// Row 0 holds single values (light colours), the table starts at row 1. It is indexed by the angle between the view
// direction and the sun around the vertical axis (the sky is mirror-symmetric around the sun's vertical plane, the
// moon is always opposite the sun) and by elevation, packed with a square root for more detail near the horizon.

const ivec2 SKY_LUT_SIZE = ivec2(64, 64);
const int SKY_LUT_ROW = 1;
const ivec2 PIXEL_LIGHT_COLOR = ivec2(0, 0);
const ivec2 PIXEL_AMBIENT_COLOR = ivec2(1, 0);
const ivec2 PIXEL_SUN_COLOR = ivec2(2, 0);

vec2 skyLutCoord(vec3 dir, vec3 sunDir) {
    vec2 a = dir.xz;
    vec2 b = sunDir.xz;
    float la = length(a);
    float lb = length(b);
    float cosAzimuth = (la > 1e-4 && lb > 1e-4) ? dot(a / la, b / lb) : 1.0;
    float u = acos(clamp(cosAzimuth, -1.0, 1.0)) / PI;
    float v = 0.5 + 0.5 * sign(dir.y) * sqrt(abs(dir.y));
    return vec2(u, v);
}

vec3 skyLutDirection(vec2 uv, vec3 sunDir) {
    float s = uv.y * 2.0 - 1.0;
    float y = sign(s) * s * s;
    float azimuth = uv.x * PI;
    vec2 sunXZ = length(sunDir.xz) > 1e-4 ? normalize(sunDir.xz) : vec2(1.0, 0.0);
    float base = atan(sunXZ.y, sunXZ.x);
    float horizontal = sqrt(max(1.0 - y * y, 0.0));
    return vec3(cos(base + azimuth) * horizontal, y, sin(base + azimuth) * horizontal);
}
