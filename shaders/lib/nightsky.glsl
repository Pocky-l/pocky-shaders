// The sky beyond the air: a field of small square stars in many shades (on top of the game's own stars), the Milky Way
// with dark dust lanes, now and then a shooting star; in the End slow violet and teal nebulae with stars around the
// game's End sky. Everything turns with the sky like the game's stars, and is drawn as squares never smaller than a
// pixel (fainter instead), so nothing flickers. Needs common; in the overworld also sky.
#ifndef NIGHTSKY_GLSL
#define NIGHTSKY_GLSL

vec3 skyHash(vec3 p) {
    p = fract(p * vec3(0.1031, 0.1030, 0.0973));
    p += dot(p, p.yxz + 33.33);
    return fract((p.xxy + p.yxx) * p.zyx);
}

float skyNoise(vec3 p) {
    vec3 i = floor(p);
    vec3 f = p - i;
    f = f * f * (3.0 - 2.0 * f);
    float a = skyHash(i).x, b = skyHash(i + vec3(1.0, 0.0, 0.0)).x;
    float c = skyHash(i + vec3(0.0, 1.0, 0.0)).x, d = skyHash(i + vec3(1.0, 1.0, 0.0)).x;
    float e = skyHash(i + vec3(0.0, 0.0, 1.0)).x, g = skyHash(i + vec3(1.0, 0.0, 1.0)).x;
    float h = skyHash(i + vec3(0.0, 1.0, 1.0)).x, k = skyHash(i + vec3(1.0, 1.0, 1.0)).x;
    return mix(mix(mix(a, b, f.x), mix(c, d, f.x), f.y), mix(mix(e, g, f.x), mix(h, k, f.x), f.y), f.z);
}

float skyFbm(vec3 p) {
    float sum = 0.0;
    float amp = 0.5;
    for (int i = 0; i < 4; i++) {
        sum += skyNoise(p) * amp;
        p = p * 2.03 + vec3(1.7, 9.2, 4.1);
        amp *= 0.5;
    }
    return sum / 0.9375;
}

// Coverage of a square at offset o from its centre (in the same units as footprint, a pixel's width), smoothed over
// one pixel and never smaller than one: below that it loses brightness instead of size.
float skySquare(vec2 o, float halfSize, float footprint) {
    float h = max(halfSize, footprint * 0.5);
    vec2 cover = saturate((h - abs(o)) / footprint + 0.5);
    return cover.x * cover.y * sqr(halfSize / h);
}

// A field of stars on a cube around the sky (c: direction in the sky's own frame). density: share of grid cells with a
// star. Returns their light.
vec3 starField(vec3 c, float pixelAngle, float density, float twinkle) {
    vec3 a = abs(c);
    float face;
    vec2 uv;
    if (a.x >= a.y && a.x >= a.z) {
        face = c.x > 0.0 ? 0.0 : 1.0;
        uv = c.yz / a.x;
    } else if (a.y >= a.z) {
        face = c.y > 0.0 ? 2.0 : 3.0;
        uv = c.xz / a.y;
    } else {
        face = c.z > 0.0 ? 4.0 : 5.0;
        uv = c.xy / a.z;
    }
    const float CELLS = 160.0;
    vec2 grid = (uv * 0.5 + 0.5) * CELLS;
    vec2 cell = floor(grid);
    vec3 h = skyHash(vec3(cell, face * 311.0));
    if (h.x > density) {
        return vec3(0.0);
    }
    vec3 k = skyHash(vec3(cell + 57.1, face * 97.0 + 3.0));
    // A pixel's width in grid units (the cube's grid is finer per angle towards its corners).
    float footprint = pixelAngle * (1.0 + dot(uv, uv)) * 0.5 * CELLS;
    vec2 o = grid - cell - (0.25 + 0.5 * h.yz);
    // Most stars are barely there, a few shine: the sky gets depth instead of an even sprinkle of equal dots (at
    // 0.04 the faint ones all came out about as bright and read as noise).
    float bright = 0.012 + 1.1 * pow(k.x, 6.0);
    float halfSize = mix(0.35, 1.2, pow(k.x, 3.0)) * footprint * 0.5 + 0.02;
    // Blue-white, white and a few warm orange stars.
    vec3 tint = k.y < 0.5 ? mix(vec3(0.7, 0.8, 1.0), vec3(1.0), k.y * 2.0) : mix(vec3(1.0), vec3(1.0, 0.78, 0.55), (k.y - 0.5) * 2.0);
    float flicker = 1.0 - twinkle * (0.5 + 0.5 * sin(frameTimeCounter * (1.5 + 2.5 * k.z) + h.y * 40.0));
    return tint * bright * flicker * skySquare(o, halfSize, footprint);
}

#ifdef DIM_OVERWORLD
// Directions in the frame of the turning sky: x towards the sun, z along the axis the sun turns around (tilted by
// sunPathRotation), so the stars and the Milky Way rise and set with the sun as the game's stars do.
vec3 celestialDirection(vec3 dir, vec3 sunDir) {
    float t = radians(sunPathRotation);
    vec3 axis = vec3(0.0, sin(t), cos(t));
    vec3 other = vec3(0.0, -sin(t), cos(t));
    if (abs(dot(sunDir, other)) < abs(dot(sunDir, axis))) {
        axis = other;
    }
    vec3 side = normalize(cross(axis, sunDir));
    vec3 toSun = cross(side, axis);
    return vec3(dot(dir, toSun), dot(dir, side), dot(dir, axis));
}

// The Milky Way: a soft band across the sky with a brighter, warmer core and dark dust lanes along its middle.
vec3 milkyWay(vec3 c) {
    const vec3 POLE = vec3(0.36, 0.55, 0.75);
    const vec3 CORE = vec3(0.83, -0.55, 0.0);
    float lat = dot(c, normalize(POLE));
    float band = exp(-lat * lat / (2.0 * 0.19 * 0.19));
    if (band < 0.01) {
        return vec3(0.0);
    }
    float core = exp(-sqr(distance(c, normalize(CORE))) / 0.35);
    float clouds = skyFbm(c * 4.0);
    float lanes = smoothstep(0.42, 0.7, skyFbm(c * 7.0 + 3.1)) * exp(-lat * lat / (2.0 * 0.05 * 0.05));
    float glow = band * (0.35 + 0.9 * clouds * clouds) * (1.0 - 0.5 * lanes) * (0.6 + 1.2 * core);
    vec3 tint = mix(vec3(0.55, 0.68, 1.0), vec3(1.0, 0.84, 0.68), core);
    return tint * glow;
}

// Now and then (about once every 20 seconds) a shooting star streaks down across the sky for half a second.
vec3 shootingStar(vec3 dir, float pixelAngle) {
    const float SLOT = 9.0;
    float t = frameTimeCounter;
    float slot = floor(t / SLOT);
    vec3 h = skyHash(vec3(slot, 3.7, 1.3));
    float age = (t - slot * SLOT - h.z * 4.0) / 0.6;
    if (h.x > 0.45 || age < 0.0 || age > 1.0) {
        return vec3(0.0);
    }
    vec3 k = skyHash(vec3(slot, 9.1, 4.4));
    float az = h.y * 6.2832;
    float el = 0.45 + 0.6 * k.z;
    vec3 start = vec3(cos(az) * cos(el), sin(el), sin(az) * cos(el));
    // Sideways and downwards across the sky, at a slant of its own.
    vec3 side = normalize(cross(vec3(0.0, 1.0, 0.0), start)) * (k.x < 0.5 ? 1.0 : -1.0);
    vec3 up = normalize(vec3(0.0, 1.0, 0.0) - start * start.y);
    float slant = mix(0.35, 1.2, fract(k.x * 7.3));
    vec3 travel = cos(slant) * side - sin(slant) * up;
    float len = 0.12 + 0.1 * k.y;
    vec3 head = normalize(start + travel * len * age);
    vec3 tail = normalize(start + travel * len * max(age - 0.4, 0.0));
    vec3 seg = head - tail;
    float s = saturate(dot(dir - tail, seg) / max(dot(seg, seg), 1e-8));
    float d = length(dir - (tail + seg * s));
    float width = pixelAngle * 0.6;
    float line = saturate((width - d) / pixelAngle + 0.5) * sqr(min(1.0, width / pixelAngle));
    float fade = smoothstep(0.0, 0.08, age) * smoothstep(1.0, 0.55, age);
    return vec3(0.85, 0.92, 1.0) * 2.5 * line * s * s * fade;
}

// The night sky's extra light for a direction: stars, the Milky Way and shooting stars, out once the twilight has
// darkened, fainter in moonlight, gone under overcast and in rain (the clouds drawn over it hide it as well).
vec3 nightSky(vec3 dir, vec3 sunDir, float pixelAngle) {
    float night = smoothstep(-0.1, -0.3, sunElevation()) * (1.0 - overcast()) * (1.0 - rainStrength);
    if (night <= 0.0 || dir.y < -0.05) {
        return vec3(0.0);
    }
    // The air near the horizon dims and reddens the faint light from space.
    float air = smoothstep(-0.05, 0.25, dir.y);
    vec3 airTint = mix(vec3(1.0, 0.8, 0.65), vec3(1.0), air);
    float moon = mix(1.0, 0.45, moonPhaseLight());
    vec3 c = celestialDirection(dir, sunDir);
    vec3 band = milkyWay(c);
    vec3 stars = starField(c, pixelAngle, 0.08 + 0.12 * min(luminance(band), 1.0), 0.3 * (1.0 - air) + 0.08);
    vec3 light = stars * 0.35 + band * 0.06 * moon;
    return (light * airTint * air + shootingStar(dir, pixelAngle)) * night;
}
#endif

#ifdef DIM_END
// The End's sky: slow clouds of violet and teal light drifting round the void, with stars between them, laid over the
// game's own End sky.
vec3 endSky(vec3 dir, float pixelAngle) {
    float turn = frameTimeCounter * 0.004;
    vec3 c = vec3(dir.x * cos(turn) - dir.z * sin(turn), dir.y, dir.x * sin(turn) + dir.z * cos(turn));
    float shape = skyFbm(c * 2.2 + vec3(0.0, frameTimeCounter * 0.003, 0.0));
    float wisps = smoothstep(0.45, 0.85, shape) * (0.6 + 0.4 * skyFbm(c * 6.0));
    float hue = skyFbm(c * 1.3 + 7.0);
    vec3 nebula = mix(vec3(0.5, 0.2, 1.0), vec3(0.1, 0.75, 0.7), smoothstep(0.35, 0.65, hue));
    vec3 stars = starField(c, pixelAngle, 0.1, 0.0);
    return nebula * wisps * 0.05 + stars * 0.3;
}
#endif

#endif
