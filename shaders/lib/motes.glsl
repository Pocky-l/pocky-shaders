// Motes in the air around the player, little squares like the game's own particles: dust glinting where the sun
// reaches it (also in a sunbeam through a window), specks drifting in the water, embers rising in the Nether, faint
// violet dust in the End.
// They are points in the world, at most one per cell of a grid walked along the view ray: they stay in place as the
// camera moves, hide behind blocks, and are never drawn smaller than a pixel (a far one is fainter, not thinner), so
// they do not flicker. No per-pixel noise.
// Needs common; in the overworld also sky and shadow (SHADOW_LOOKUP).
#ifndef MOTES_GLSL
#define MOTES_GLSL

const float MOTE_CELL = 2.5;

vec3 moteHash(vec3 p) {
    p = fract(p * vec3(0.1031, 0.1030, 0.0973));
    p += dot(p, p.yxz + 33.33);
    return fract((p.xxy + p.yxx) * p.zyx);
}

// Coverage of a square facing the camera (the game's particles are squares of texture pixels) at offset o from its
// centre, edges smoothed over one pixel (footprint = a pixel's width in blocks there). Never smaller than a pixel: a
// far square that shrinks below one loses brightness instead (the same light on more area).
float moteSquare(vec2 o, float halfSize, float footprint) {
    float h = max(halfSize, footprint * 0.5);
    vec2 cover = saturate((h - abs(o)) / footprint + 0.5);
    return cover.x * cover.y * sqr(halfSize / h);
}

// Light of the motes along a view ray (dir from the camera, normalised) up to the first surface at sceneDist.
vec3 ambientMotes(vec3 dir, float sceneDist) {
    if (MOTES <= 0.0) {
        return vec3(0.0);
    }
    float time = frameTimeCounter;
    // Angular size of one pixel: a mote is at least this wide.
    float pixelAngle = 2.0 / (gbufferProjection[1][1] * viewHeight);
    vec3 camRight = gbufferModelViewInverse[0].xyz;
    vec3 camUp = gbufferModelViewInverse[1].xyz;

#ifdef DIM_OVERWORLD
    float underwater = float(isEyeInWater == 1);
    float outdoor = outdoorShare();
    // Rain washes the dust out of the open air; in a house it stays.
    float dry = mix(1.0, 1.0 - rainStrength, outdoor);
    vec3 lightDir = lightDirection();
    vec3 direct = directLightColor();
    // Dust shows best against the dark: in a room with a sunbeam, in the shade of a forest. Out in the bright open it
    // is only a sparkle here and there when looking towards the sun.
    float dust = dry * mix(1.0, 0.55, outdoor) * float(isEyeInWater == 0);
    float sunGlint = 0.03 + 0.3 * miePhase(dot(dir, lightDir), 0.72);
    // Specks in the water, lit from above by the light that comes down to the swimmer.
    vec3 waterLight = vec3(0.45, 0.8, 1.0) * (luminance(ambientLightColor()) * 0.5 + luminance(direct) * 0.12) / PI
            * (0.15 + 0.85 * float(eyeBrightnessSmooth.y) / 240.0) * exp(-0.06 * eyeWaterDepth()) + vec3(0.0004, 0.001, 0.0015);
    // The air drifts slowly with the wind, the water sinks a little.
    vec3 drift = mix(vec3(0.05, 0.0, 0.03), vec3(0.012, -0.04, 0.0), underwater) * time;
    float range = 14.0;
#elif defined DIM_NETHER
    // Embers rise from the lava seas below.
    vec3 drift = vec3(0.02, 0.35, 0.01) * time;
    float range = MOTE_RANGE;
#else
    vec3 drift = vec3(0.02, 0.008, -0.015) * time;
    float range = min(MOTE_RANGE, 18.0);
#endif

    vec3 origin = (cameraPosition - drift) / MOTE_CELL;
    vec3 cell = floor(origin);
    vec3 stepSign = vec3(dir.x >= 0.0 ? 1.0 : -1.0, dir.y >= 0.0 ? 1.0 : -1.0, dir.z >= 0.0 ? 1.0 : -1.0);
    vec3 tDelta = MOTE_CELL / max(abs(dir), vec3(1e-5));
    vec3 tMax = (stepSign * (cell - origin) + max(stepSign, 0.0)) * tDelta;
    float limit = min(sceneDist, range);
    float t = 0.0;
    vec3 sum = vec3(0.0);

    for (int i = 0; i < MOTE_STEPS; i++) {
        if (t > limit) {
            break;
        }
        vec3 h = moteHash(cell);
        vec3 k = moteHash(cell + 71.37);
        // Each mote hovers around its own spot, inside its cell: 0.3..0.7 of the cell plus a wander of at most 0.17,
        // so it never comes closer than a third of a block to the cell's edge and the walk never cuts it off.
        float phase = k.x * 6.2832;
        vec3 wander = vec3(sin(time * (0.21 + 0.2 * h.y) + phase), sin(time * (0.17 + 0.15 * h.z) + phase * 1.7),
                cos(time * (0.19 + 0.18 * h.x) + phase * 2.3)) * 0.17;
        vec3 rel = (cell + 0.3 + 0.4 * h + wander - origin) * MOTE_CELL;
        float along = dot(rel, dir);
        if (along > 0.25 && along < sceneDist) {
            vec3 off = rel - dir * along;
            vec2 o = vec2(dot(off, camRight), dot(off, camUp));
            float footprint = pixelAngle * along;
            float fade = smoothstep(range, range * 0.65, along) * smoothstep(0.25, 1.2, along);
#ifdef DIM_OVERWORLD
            if (underwater > 0.5) {
                if (k.z < 0.55) {
                    // A drifting speck in the water, dimmed by the water between it and the eye.
                    float spot = moteSquare(o, 0.012, footprint);
                    sum += waterLight * (1.2 + 0.8 * h.z) * spot * fade * exp(-0.12 * along);
                }
            } else if (k.z < 0.5 && dust > 0.0 && along < 14.0) {
                // A speck of dust turning in the light: it catches the sun now and then.
                float spot = moteSquare(o, 0.008, footprint);
                if (spot > 0.002) {
                    float lit = 1.0;
#ifdef SHADOWS
                    lit = opaqueShadowAt(rel);
#endif
                    float turn = 0.45 + 0.55 * sqr(sin(time * (1.3 + h.x) + phase * 3.0));
                    sum += direct / PI * sunGlint * lit * turn * spot * dust * fade * smoothstep(14.0, 9.0, along);
                }
            }
#elif defined DIM_NETHER
            if (k.z < 0.07) {
                // An ember: it flares up, drifts upwards and burns out.
                float life = fract(time * (0.08 + 0.06 * h.x) + h.y);
                float glow = smoothstep(0.0, 0.1, life) * smoothstep(1.0, 0.45, life)
                        * (0.75 + 0.25 * sin(time * 9.0 + phase * 5.0));
                float spot = moteSquare(o, 0.025, footprint) + 0.12 * moteSquare(o, 0.07, footprint);
                sum += vec3(1.0, 0.36, 0.07) * 1.6 * glow * spot * fade;
            }
#else
            if (k.z < 0.14) {
                float spot = moteSquare(o, 0.014, footprint);
                float twinkle = 0.5 + 0.5 * sin(time * (0.6 + 0.5 * h.x) + phase * 2.0);
                sum += vec3(0.62, 0.45, 1.0) * 0.22 * twinkle * spot * fade;
            }
#endif
        }
        // On to the next cell along the ray.
        if (tMax.x < tMax.y && tMax.x < tMax.z) {
            t = tMax.x;
            tMax.x += tDelta.x;
            cell.x += stepSign.x;
        } else if (tMax.y < tMax.z) {
            t = tMax.y;
            tMax.y += tDelta.y;
            cell.y += stepSign.y;
        } else {
            t = tMax.z;
            tMax.z += tDelta.z;
            cell.z += stepSign.z;
        }
    }
    return sum * MOTES * (1.0 - blindness) * (1.0 - darknessFactor);
}

#endif
