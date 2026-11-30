// Water (refraction, absorption, reflections), translucent blocks, fog, underwater view and light shafts.

#include "/lib/common.glsl"
#include "/lib/atmosphere.glsl"
#include "/lib/tonemap.glsl"
#ifdef DIM_OVERWORLD
uniform sampler2D colortex7;
#include "/lib/sky.glsl"
#define CLOUD_LOOKUP
#include "/lib/clouds.glsl"
#define SHADOW_LOOKUP
#include "/lib/shadow.glsl"
#endif
#include "/lib/lighting.glsl"
#include "/lib/fog.glsl"
#include "/lib/water.glsl"
#include "/lib/motes.glsl"

uniform sampler2D colortex0;
uniform sampler2D colortex1;
uniform sampler2D colortex2;
uniform sampler2D colortex3;
uniform sampler2D colortex4;
// Particles, rain and snow (premultiplied by their blending), laid over everything else.
uniform sampler2D colortex8;
// Volumetric light from the previous pass (volumetrics.fsh), marched with a 4x4 pattern of offsets.
uniform sampler2D colortex9;
// Depth of the nearest vanilla translucent surface (gbuffers_water), 1 where there is none.
uniform sampler2D colortex10;
uniform sampler2D depthtex0;
uniform sampler2D depthtex1;
// Depth without translucents and without the hand.
uniform sampler2D depthtex2;
#ifdef DISTANT_HORIZONS
uniform sampler2D dhDepthTex0;
uniform sampler2D dhDepthTex1;
uniform mat4 dhProjectionInverse;
uniform int dhRenderDistance;
#endif

in vec2 texcoord;

/* RENDERTARGETS: 0,5 */
layout(location = 0) out vec4 outColor;
layout(location = 1) out vec4 outBloom;

// View position of the nearest surface (opaque only when opaqueOnly); DH terrain fills in beyond vanilla chunks.
vec3 viewPosition(vec2 uv, bool opaqueOnly) {
    float depth = opaqueOnly ? texture(depthtex1, uv).r : texture(depthtex0, uv).r;
#ifdef DISTANT_HORIZONS
    if (depth >= 1.0) {
        float d = opaqueOnly ? texture(dhDepthTex1, uv).r : texture(dhDepthTex0, uv).r;
        if (d < 1.0) {
            return projectAndDivide(dhProjectionInverse, vec3(uv, d) * 2.0 - 1.0);
        }
    }
#endif
    return screenToView(vec3(uv, depth));
}

bool isSkyAt(vec2 uv) {
    bool sky = texture(depthtex0, uv).r >= 1.0;
#ifdef DISTANT_HORIZONS
    sky = sky && texture(dhDepthTex0, uv).r >= 1.0;
#endif
    return sky;
}

bool isOpaqueSkyAt(vec2 uv) {
    bool sky = texture(depthtex1, uv).r >= 1.0;
#ifdef DISTANT_HORIZONS
    sky = sky && texture(dhDepthTex1, uv).r >= 1.0;
#endif
    return sky;
}

vec4 unpackWater(float encoded) {
    float v = floor(encoded * 65535.0 + 0.5);
    vec4 q = vec4(floor(v / 4096.0), mod(floor(v / 256.0), 16.0), mod(floor(v / 16.0), 16.0), mod(v, 16.0));
    return q / 15.0;
}

// View depth of the nearest opaque surface (vanilla chunks, then Distant Horizons), -1e6 for the sky.
float opaqueViewZ(vec2 uv) {
    float depth = texture(depthtex1, uv).r;
    // The hand and the held item (squeezed into depths around 0.5) are not part of the world: reflections and the
    // depth of the water pass under them.
    if (depth < 0.56) {
        depth = texture(depthtex2, uv).r;
    }
    if (depth < 1.0) {
        return screenToView(vec3(uv, depth)).z;
    }
#ifdef DISTANT_HORIZONS
    float dh = texture(dhDepthTex1, uv).r;
    if (dh < 1.0) {
        return projectAndDivide(dhProjectionInverse, vec3(uv, dh) * 2.0 - 1.0).z;
    }
#endif
    return -1e6;
}

#if WATER_REFLECTIONS == 2 && SSR_STEPS > 0
// Screen-space reflection against the opaque depth (Distant Horizons terrain included, so far shores show up in the
// water). Returns rgb + confidence and, through hitView, where the ray hit.
vec4 screenReflection(vec3 viewPos, vec3 viewDir, float noise, out vec3 hitView) {
    hitView = vec3(0.0);
    // Small steps near the water that grow along the ray: coarse first steps sliced reflected walls into bands (rows
    // that happened to land a step on a ledge showed it, the rows between missed it).
    const float GROWTH = SSR_STEPS <= 16 ? 1.25 : 1.18;
    vec3 rayStep = viewDir * (0.25 + 0.02 * length(viewPos));
    vec3 pos = viewPos + rayStep * noise;
    bool wasBehind = false;
    for (int i = 0; i < SSR_STEPS; i++) {
        pos += rayStep;
        rayStep *= GROWTH;
        vec3 screen = viewToScreen(pos);
        if (any(lessThan(screen.xy, vec2(0.0))) || any(greaterThan(screen.xy, vec2(1.0))) || pos.z > -near) {
            break;
        }
        float diff = opaqueViewZ(screen.xy) - pos.z;
        bool behind = diff > 0.0;
        // A step that just went behind a surface, or one that is close behind a surface: search the crossing, then
        // accept it only if the ray really touches that surface there. A ray that merely passes behind an object (a
        // gap of more than a block or so) marches on - accepting those smeared trees and shores downwards.
        bool test = behind && (!wasBehind || diff < length(rayStep) * 1.5);
        wasBehind = behind;
        if (test) {
            vec3 a = pos - rayStep / GROWTH;
            vec3 b = pos;
            for (int j = 0; j < 5; j++) {
                vec3 m = (a + b) * 0.5;
                if (opaqueViewZ(viewToScreen(m).xy) > m.z) {
                    b = m;
                } else {
                    a = m;
                }
            }
            vec2 uv = viewToScreen(b).xy;
            if (opaqueViewZ(uv) - b.z > 0.4 + 0.02 * length(b)) {
                continue;
            }
            // Never mirror the hand, the held item or models some mods draw after the terrain (not in depthtex1, but
            // their colour is in colortex0 over the surface the ray found): the water showed the player's arm.
            float hitDepth = texture(depthtex0, uv).r;
            if (hitDepth < 0.56 || hitDepth < texture(depthtex1, uv).r - 2e-6
                    && hitDepth < texture(colortex10, uv).r - 2e-6) {
                return vec4(0.0);
            }
            vec2 edge = smoothstep(vec2(0.0), vec2(0.08), uv) * smoothstep(vec2(1.0), vec2(0.92), uv);
            // Rays that ran long are the least reliable: fade them out rather than end on a hard line.
            float reach = 1.0 - smoothstep(0.6, 1.0, float(i) / float(SSR_STEPS));
            hitView = b;
            return vec4(texture(colortex0, uv).rgb, edge.x * edge.y * reach);
        }
    }
    return vec4(0.0);
}
#endif

#ifdef GLOSSY_REFLECTIONS
// Polished stone, glazed blocks, gems and metals (blockFinish) mirror their surroundings: the sky where they see it,
// the world itself through screen-space reflections, and - where neither reaches, deep in a cave - simply their own
// colour, so they never turn darker than vanilla. A dielectric only shows a faint reflection head-on and more at a
// grazing angle (Fresnel); a metal reflects strongly, in its own colour. Rougher finishes get a weaker, sky-only
// reflection (a sharp mirror image on a rough surface looked like glass).
vec3 glossyReflection(vec3 color, vec2 uv) {
    vec4 data = texture(colortex1, uv);
    vec3 gloss = decodeGloss(data.w);
    if (gloss.x <= 0.0) {
        return color;
    }
    vec3 viewPos = viewPosition(uv, true);
    float dist = length(viewPos);
    vec3 n = decodeNormal(data.xy);
    vec3 v = viewPos / max(dist, 1e-4);
    float skyLight = mod(floor(data.z * 65535.0 + 0.5), 256.0) / 255.0;
    float smoothness = sqr(1.0 - gloss.y);
    vec3 rv = reflect(v, n);
    float metal = gloss.z;
    // A metal's diffuse light was held back to three quarters in the gbuffers (lighting.glsl): its own colour as
    // the fallback reflection makes up for it.
    vec3 own = color / (1.0 - 0.25 * metal);
#ifdef DIM_OVERWORLD
    vec3 rw = mat3(gbufferModelViewInverse) * rv;
    // Rays heading down see the ground, darker than the sky at the horizon.
    vec3 skyRefl = sampleSkyLut(normalize(vec3(rw.x, max(rw.y, 0.02), rw.z)), sunDirection())
            * mix(0.3, 1.0, smoothstep(-0.25, 0.05, rw.y));
    skyRefl = vanillaLightResponse(skyRefl);
#elif defined DIM_NETHER
    vec3 skyRefl = dimensionFogColor();
#else
    vec3 skyRefl = own;
#endif
    vec3 env = mix(own, skyRefl, smoothstep(0.3, 0.9, skyLight));
#if WATER_REFLECTIONS == 2 && SSR_STEPS > 0
    float ssrWeight = (1.0 - smoothstep(0.25, 0.5, gloss.y)) * (1.0 - smoothstep(48.0, 96.0, dist));
    if (ssrWeight > 0.0) {
        vec3 hitView;
        vec4 hit = screenReflection(viewPos + n * 0.02, rv, 0.5, hitView);
        env = mix(env, hit.rgb, hit.a * ssrWeight);
    }
#endif
    float nv = saturate(dot(n, -v));
    if (metal > 0.5) {
        // The hue of the lit metal itself tints what it reflects.
        vec3 tint = own / max(max(own.r, max(own.g, own.b)), 1e-4);
        float weight = gloss.x * (0.45 + 0.55 * smoothness);
        return mix(color, env * mix(tint, vec3(1.0), pow(1.0 - nv, 5.0)), weight);
    }
    float fresnel = fresnelSchlick(nv, gloss.x) * (0.25 + 0.75 * smoothness);
    return mix(color, env, fresnel);
}
#endif

#ifdef DIM_OVERWORLD
// The volumetric light averaged over the 4x4 block of pixels its offsets repeat in, skipping pixels at a very different
// depth (the edge of a tree against the sky keeps its outline).
vec3 volumetricLight(vec2 uv) {
    vec2 px = 1.0 / vec2(viewWidth, viewHeight);
    float centre = linearizeDepth(texture(depthtex0, uv).r);
    vec3 sum = vec3(0.0);
    float weight = 0.0;
    for (int y = -2; y <= 1; y++) {
        for (int x = -2; x <= 1; x++) {
            vec2 p = uv + (vec2(x, y) + 0.5) * px;
            float d = linearizeDepth(texture(depthtex0, p).r);
            float w = 1.0 / (1.0 + abs(d - centre) / max(centre * 0.1, 0.5));
            sum += texture(colortex9, p).rgb * w;
            weight += w;
        }
    }
    return sum / weight;
}
#endif

// Faint light every water keeps in the dark, neutral and a little cool: an amber floor (the torch colour, with no
// torch near) dyed streams and waterfalls in a dark cave brown.
const vec3 WATER_DARK_LIGHT = vec3(0.011, 0.013, 0.015);

// normalSpread: screen-space change of the water normal per pixel (taken outside any branch).
vec3 shadeWater(vec3 color, vec3 surfaceView, vec4 waterData, vec2 uv, float normalSpread) {
    vec3 worldNormal = decodeWaterNormal(waterData.xy);
    float runningFoam = decodeWaterFoam(waterData.xy);
    // Torches, lanterns, sea lanterns and glowstone light the water around them like any block: lit only by the sky,
    // the water stayed dark next to a lamp, and lamps under it hardly showed from above.
    // A softer falloff than on blocks (the light spreads through the water): the steep curve drew the game's diamond
    // of light levels as sharp rings around the lamp.
    float waterBlock = decodeWaterBlockLight(waterData.xy);
    vec3 blockGlow = blockLightColor() * (waterBlock * waterBlock * 0.45 + waterBlock * 0.05) * BLOCK_LIGHT_EXPOSURE
            / sceneExposure();
    // Stored foam in fifteenths: still water 0..1 (its texture sheen), 2 a tagged Petrichor puddle, streams and
    // waterfalls 3 and more.
    float foamCode = floor(runningFoam * 15.0 + 0.5);
    bool running = foamCode > 2.5;
    vec4 tintSky = unpackWater(waterData.z);
    vec3 tint = tintSky.rgb;
    float sky = tintSky.a;
    vec3 viewNormal = mat3(gbufferModelView) * worldNormal;
    vec3 viewDir = normalize(surfaceView);
    vec3 surfacePlayer = mat3(gbufferModelViewInverse) * surfaceView;
    // Rain puddles (Petrichor draws them as water a hair above the ground): still water with rings from the drops
    // instead of waves, no caustics or foam. Petrichor 1.3.2+ tags them; with an older one they are told by the ground
    // just under the top of the water (real water is at least 0.89 blocks deep), which took a waterfall seen from below
    // for one before the test was limited to tops.
    bool puddle = isEyeInWater == 0 && abs(foamCode - 2.0) < 0.5;
    if (!petrichorMarksPuddles() && isEyeInWater == 0 && worldNormal.y > 0.5 && !isOpaqueSkyAt(uv)) {
        vec3 groundBelow = mat3(gbufferModelViewInverse) * viewPosition(uv, true);
        float film = surfacePlayer.y - groundBelow.y;
        puddle = puddle || film > -0.05 && film < 0.25;
    }
    // Rings from the drops where rain reaches still water: puddles are flat besides them, lakes, rivers and the sea
    // get them over their waves, many of them in a downpour. Rings smaller than a pixel only shimmer, so they fade
    // out in the distance. Their crests and splashes also catch light (added at the end), or they hardly showed.
    float ringGlow = 0.0;
    if (puddle) {
        worldNormal = vec3(0.0, 1.0, 0.0);
    }
    if ((puddle || !running && worldNormal.y > 0.5) && isEyeInWater == 0) {
        float ringFade = rainRingFade(length(surfacePlayer), sky);
        if (ringFade > 0.0) {
            vec3 rings = rainRings((surfacePlayer + cameraPosition).xz, ringFade);
            worldNormal = normalize(worldNormal + vec3(-rings.x, 0.0, -rings.y));
            ringGlow = saturate(rings.z);
        }
        viewNormal = mat3(gbufferModelView) * worldNormal;
    }

    // The face's own normal without the waves: up or down for the surface (seen from below it faces down), the
    // nearest horizontal axis for the side of a stream or a waterfall.
    vec3 faceNormal = vec3(0.0, worldNormal.y >= 0.0 ? 1.0 : -1.0, 0.0);
    if (abs(worldNormal.y) < 0.5) {
        faceNormal = abs(worldNormal.x) > abs(worldNormal.z) ? vec3(sign(worldNormal.x), 0.0, 0.0)
                : vec3(0.0, 0.0, sign(worldNormal.z));
    }
    vec3 flatNormal = mat3(gbufferModelView) * faceNormal;
    // A waterfall or the side of a stream, against the flowing top of a river or a pool, which should look like the
    // still water around it: only the current's streaks move across it.
    bool falling = running && faceNormal.y == 0.0;

    // Refraction: look up the scene below with an offset from the waves, unless that lands in front of the water.
    vec2 refractUv = uv;
#ifdef WATER_REFRACTION
    if (isEyeInWater <= 1) {
        float behind = length(viewPosition(uv, true) - surfaceView);
        vec2 offset = (viewNormal.xy - flatNormal.xy) * 0.05 * saturate(behind * 0.25);
        // None through streams and waterfalls (like vanilla): their streaks smeared and stretched the blocks behind.
        offset *= running ? 0.0 : 1.0;
        offset /= max(1.0, -surfaceView.z * 0.08);
        // Where the full offset lands on something in front of the water (a shore, a boat), try half of it before
        // giving up: switching straight to no offset drew hard outlines around everything at the water's edge.
        float surfaceDepth = texture(depthtex0, uv).r;
        if (texture(depthtex1, uv + offset).r > surfaceDepth) {
            refractUv = uv + offset;
        } else if (texture(depthtex1, uv + offset * 0.5).r > surfaceDepth) {
            refractUv = uv + offset * 0.5;
        }
    }
#endif
    vec3 below = texture(colortex0, refractUv).rgb;
    vec3 floorView = viewPosition(refractUv, true);
    bool floorIsSky = isOpaqueSkyAt(refractUv);
    float waterDist = floorIsSky && isEyeInWater == 0 ? 64.0 : length(floorView - surfaceView);
    float surfaceDist = length(surfaceView);
    vec3 floorPlayer = mat3(gbufferModelViewInverse) * floorView;
    // Vertical water depth under this pixel (caustics, foam).
    float depthBelow = floorIsSky ? 64.0 : surfacePlayer.y - floorPlayer.y;
#ifdef DISTANT_HORIZONS
    // DH water: LOD sea floors are coarse and its depth is unreliable; never let it look shallower than a few blocks.
    // Vanilla water eases into the same floor towards the border, so the switch to LODs does not show as a line.
    float minDepth = texture(depthtex0, uv).r >= 1.0 ? 4.0 : 4.0 * smoothstep(far * 0.7, far, surfaceDist);
    waterDist = max(waterDist, minDepth);
#endif

#ifdef DIM_OVERWORLD
    // Under water sunlight is spread by the waves and by the water itself: it reaches the walls of a pool or a bank
    // almost as well as the floor. Lit as in the open air, the shaded wall showed through the surface as a dark blue
    // band along the shore, like a second, deeper layer of water. The direct share of each submerged surface's light
    // is redone as diffuse light (by how much it faces up, not where the sun is), which lifts the walls turned away from
    // the sun and leaves the sunlit floor almost as it was. Per surface, so no seams. By the facing only: the shadow
    // map in it is far coarser than the pixel shadows and laid pale, blocky patches over the shadows under water.
    if (isEyeInWater == 0 && !floorIsSky && faceNormal.y > 0.5 && !puddle && waterDist < 16.0) {
        vec3 bottomNormal = mat3(gbufferModelViewInverse) * decodeNormal(texture(colortex1, refractUv).xy);
        vec3 l = lightDirection();
        float sunNow = saturate(dot(bottomNormal, l));
        float sunSpread = mix(sunNow, (0.45 + 0.55 * bottomNormal.y) * saturate(l.y * 1.5), 0.75);
        float ambient = luminance(ambientLightColor());
        float direct = luminance(directLightColor());
        float ratio = (ambient + direct * sunSpread) / max(ambient + direct * sunNow, 1e-4);
        below *= clamp(ratio, 0.6, 3.0);
    }
#endif

#if defined WATER_CAUSTICS && defined DIM_OVERWORLD
    // Sunlight focused by the waves draws moving bright veins on a shallow, sunlit bottom.
    if (isEyeInWater == 0 && !floorIsSky && !puddle) {
        float fade = smoothstep(0.2, 0.7, depthBelow) * (1.0 - smoothstep(3.0, 9.0, depthBelow))
                * (1.0 - smoothstep(32.0, 96.0, length(floorPlayer)));
        if (fade > 0.0) {
            vec3 l = lightDirection();
            // The pattern belongs to the surface the light came through.
            vec2 p = (floorPlayer + cameraPosition).xz + l.xz / max(l.y, 0.25) * depthBelow;
            // Only the sun focuses visible veins (moonlight drew bright lines on the night pool floor).
            float caustics = waterCaustics(p) * fade * smoothstep(0.1, 0.35, l.y) * (1.0 - rainStrength)
                    * smoothstep(0.0, 0.1, sunDirection().y)
                    * smoothstep(0.5, 0.9, sky) * cloudShadow(surfacePlayer, l);
            below *= 1.0 + caustics * 0.8;
            // Lamplight shining into still water draws the same veins on the floor around the lamp, slower and
            // softer: a lantern by a cave pool, glow berries over an underground lake, a torch by a pond at night.
            float lampLight = running ? 0.0 : smoothstep(0.2, 0.65, waterBlock);
            if (lampLight > 0.0) {
                vec2 q = (floorPlayer + cameraPosition).xz * 0.8;
                below *= 1.0 + waterCausticsAt(q, frameTimeCounter * 0.22) * lampLight * 1.4;
            }
        }
    }
#endif

    vec3 result;
    // How far out at sea: the floor drops away from the shore, so the depth under the surface tells (open ocean is
    // 15..30 blocks deep). Water over the far end of the world (no floor seen) counts as open sea.
    float sea = floorIsSky ? 1.0 : smoothstep(3.0, 28.0, depthBelow);
    if (puddle) {
        sea = 0.0;
    }
    if (isEyeInWater == 1) {
        // Seen from below. Within Snell's window (about 49 degrees around straight up) the world above shows through,
        // bent by the waves; further out the surface mirrors the water below it (total internal reflection), so the
        // sky does not show through it like through a pane of glass.
        vec3 down = worldNormal.y <= 0.0 ? worldNormal : -worldNormal;
        float cosI = saturate(dot(-normalize(surfacePlayer), down));
        float sinT2 = 1.777 * (1.0 - cosI * cosI);
        float through = 0.0;
        if (abs(worldNormal.y) < 0.5) {
            // The side of a water column (standing in a stream or a waterfall, at the edge of the water): the water
            // simply continues into the air there - no surface to reflect from, the world beyond stays in view.
            through = 1.0;
        } else if (sinT2 < 1.0) {
            float cosT = sqrt(1.0 - sinT2);
            float rs = (1.333 * cosI - cosT) / (1.333 * cosI + cosT);
            float rp = (1.333 * cosT - cosI) / (1.333 * cosT + cosI);
            through = 1.0 - 0.5 * (rs * rs + rp * rp);
        }
#ifdef DIM_OVERWORLD
        vec3 light = (ambientLightColor() * 0.6 + directLightColor() * 0.15) / PI * sky;
#else
        vec3 light = vec3(0.04);
#endif
        vec3 mirrored = (light + blockGlow * 0.5) * vec3(0.05, 0.22, 0.26) * 1.4 + vec3(0.002, 0.006, 0.008);
        result = mix(mirrored, below * 0.9, through);
    } else {
        // Absorption (reds go first) and in-scattered light colour the water with depth; out at sea the bottom fades
        // away sooner.
        vec3 absorb = (vec3(0.40, 0.11, 0.08) + (1.0 - tint) * 0.12) / WATER_CLARITY * (1.0 + 1.5 * sea);
        // Swamp and mangrove water (the game tints it olive and green instead of blue) is murky with peat: the blue
        // goes first and the bottom is gone within a couple of blocks under an olive-brown body.
        float murky = smoothstep(-0.05, 0.06, tint.g - tint.b);
        absorb = mix(absorb, vec3(0.55, 0.42, 0.8) / WATER_CLARITY, murky);
        vec3 transmit = exp(-absorb * waterDist);
#ifdef DIM_OVERWORLD
        vec3 light = (ambientLightColor() * 0.6 + directLightColor() * 0.15) / PI * sky * sky;
#else
        vec3 light = vec3(0.04);
#endif
        light = vanillaLightResponse(light + WATER_DARK_LIGHT);
        // Shallows glow turquoise over the bottom, open deep water turns a darker, richer blue.
        vec3 shallowScatter = mix(vec3(0.05, 0.22, 0.26), tint * vec3(0.3, 0.5, 0.55), 0.5);
        vec3 deepScatter = mix(vec3(0.02, 0.10, 0.22), tint * vec3(0.15, 0.3, 0.5), 0.5);
        // Open sea: a deep marine blue (darker and greyer, the ocean read as a dull navy pool).
        vec3 seaScatter = deepScatter * vec3(0.4, 0.6, 0.78);
        vec3 scatterColor = light * mix(mix(shallowScatter, deepScatter, smoothstep(3.0, 18.0, waterDist)), seaScatter, sea);
        // Churned storm water turns slate grey-green.
        scatterColor = mix(scatterColor, vec3(luminance(scatterColor)) * vec3(0.8, 1.0, 1.0), 0.5 * thunderStrength);
        scatterColor = mix(scatterColor, light * vec3(0.05, 0.065, 0.03), murky);
        // The game's water colour (the biome tint) filters what shows through, as on vanilla's water texture: by
        // absorption alone a one-block pool over sand was a clear, almost white pane.
        vec3 tintFilter = sqrt(srgbToLinear(tint) / max(max(tint.r, max(tint.g, tint.b)), 0.05));
        float tintAmount = puddle ? 0.15 : 0.4 + 0.3 * (1.0 - exp(-waterDist * 0.6));
        below *= mix(vec3(1.0), tintFilter, tintAmount);
        result = below * transmit + scatterColor * (1.0 - exp(-waterDist * 0.4 / WATER_CLARITY));
        result *= mix(0.7, 1.0, smoothstep(0.1, 0.8, waterDist));
        if (!running && !puddle) {
            // Shallow water keeps some of vanilla's own colour, the biome tint lit like a block: over light sand a
            // one-block pool was a milky white pane next to the game's clear blue. Deep water is coloured by its depth.
#ifdef DIM_OVERWORLD
            vec3 bodyLight = (ambientLightColor() + directLightColor() * saturate(lightDirection().y)) / PI * sky;
#else
            vec3 bodyLight = vec3(0.05);
#endif
            bodyLight = vanillaLightResponse(bodyLight + WATER_DARK_LIGHT) + blockGlow;
            // Away from the sky (a cave pool) the water stays clear: lit only by lamps, the body colour turned a pool
            // over moss or stone into a pale grey slab.
            float share = 0.35 * (1.0 - smoothstep(1.5, 8.0, waterDist)) * mix(0.3, 1.0, smoothstep(0.2, 0.7, sky));
            result = mix(result, srgbToLinear(tint) * 0.55 * bodyLight, share);
        }
        // The lamp's light scattered in the water: warm near it, turning the water's own blue-green with depth (the
        // red goes first). A puddle's film is too thin to glow - the lit ground shows through it. Still water is
        // clear: a faint teal glow only (a stronger, warm one turned a lamp-lit cave pool to milk).
        vec3 glowColor = mix(vec3(1.0), vec3(0.45, 0.8, 0.85) * mix(vec3(1.0), srgbToLinear(tint) * 1.5, 0.3),
                running ? smoothstep(0.5, 4.0, waterDist) : smoothstep(0.1, 2.0, waterDist));
        result += blockGlow * glowColor * (running ? 0.35 : 0.2) * (1.0 - exp(-waterDist * 0.7 / WATER_CLARITY));
        if (running) {
            // A stream or a waterfall is only a block or less of water: by absorption alone it was clear as glass.
            // Like vanilla's flowing water it carries its own body colour: the biome's water tint, lit like a block.
#ifdef DIM_OVERWORLD
            vec3 bodyLight = (ambientLightColor() + directLightColor() * saturate(dot(worldNormal, lightDirection())))
                    / PI * sky;
#else
            vec3 bodyLight = vec3(0.05);
#endif
            bodyLight = vanillaLightResponse(bodyLight + WATER_DARK_LIGHT) + blockGlow;
            // Lit like whatever shows behind it (a torch-lit cave wall), never darker: in a dark cave the falling water
            // was only the faint amber floor light - a muddy brown curtain hiding the cave behind it.
            bodyLight = max(bodyLight, vec3(luminance(below) * 2.0));
            // Over a deeper pool the absorption colours it already: a body colour there turned the flowing water
            // into a pale sheet next to the dark still water.
            float body = falling ? 0.5 : 0.5 * (1.0 - smoothstep(0.4, 1.5, waterDist));
            result = mix(result, srgbToLinear(tint) * 0.6 * bodyLight, body);
        }
    }

#if WATER_REFLECTIONS > 0
    if (isEyeInWater == 0) {
        // Reflections see the waves at half strength: the full slopes shattered the mirrored shore into a wobbling
        // mess (the glitter below keeps the full waves).
        vec3 reflectNormal = normalize(mix(flatNormal, viewNormal, running ? 0.35 : 0.5));
        vec3 reflectView = reflect(viewDir, reflectNormal);
        // A thin water film on dark ground reads mostly as reflection: shallow water gets a stronger sheen.
        float shallow = 1.0 - smoothstep(0.1, 0.8, waterDist);
        float fresnel = 0.07 + 0.55 * fresnelSchlick(dot(-viewDir, viewNormal), mix(0.02, 0.05, shallow));
        // Grazing views of far water would turn it into a white mirror of the sky; keep its colour like near water.
        fresnel *= mix(1.0, 0.7, smoothstep(80.0, 400.0, surfaceDist));
        // Broken, falling water is no mirror: a waterfall reflected the sky like a pane of glass.
        fresnel *= falling ? 0.5 : 1.0;
        // Open sea keeps more of its deep blue under the pale sky it mirrors.
        fresnel *= mix(1.0, 0.82, sea);
        // Still water away from the sky (a cave pool, an underground lake) lies calm: a true mirror at a low angle,
        // dark and clear looking down into it.
        float calm = running || puddle ? 0.0 : 1.0 - smoothstep(0.2, 0.6, sky);
        fresnel = mix(fresnel, 0.02 + 0.98 * pow(1.0 - saturate(dot(-viewDir, viewNormal)), 5.0), calm);
        // Where nothing is found to mirror (no hit on screen, and no open sky above - a cave, under a roof) the water
        // keeps its own colour: mirroring black there cut dark, ragged bands into the reflection.
        vec3 reflection = result;
#ifdef DIM_OVERWORLD
        vec3 reflectWorld = mat3(gbufferModelViewInverse) * reflectView;
        reflectWorld.y = abs(reflectWorld.y);
        vec3 skyRefl = sampleSkyLut(reflectWorld, sunDirection());
#if CLOUDS > 0 && QUALITY > 0
        vec4 clouds = cloudReflection(surfacePlayer + cameraPosition, reflectWorld, lightDirection(), directLightColor(),
                ambientLightColor(), skyRefl);
        skyRefl = skyRefl * clouds.a + clouds.rgb;
#endif
        // An overcast night sky still glows a little in reflections.
        skyRefl = max(skyRefl, ambientLightColor() / PI * 0.5);
        reflection = mix(result, skyRefl, smoothstep(0.3, 0.85, sky));
#endif
#if WATER_REFLECTIONS == 2 && SSR_STEPS > 0
        // Fixed ray offset: a per-pixel one only sparkles without temporal filtering.
        vec3 hitView;
        vec4 ssr = screenReflection(surfaceView, reflectView, 0.5, hitView);
        if (ssr.a > 0.0) {
            // The reflected land is as hazy as the land itself seen from here (unfogged, far hills stood out sharp
            // and dark in the water).
#ifdef DISTANT_HORIZONS
            float reflectRange = max(far, float(dhRenderDistance));
#else
            float reflectRange = far;
#endif
            ssr.rgb = applyFog(ssr.rgb, mat3(gbufferModelViewInverse) * hitView, reflectRange);
        }
        reflection = mix(reflection, ssr.rgb, ssr.a);
#endif
        result = mix(result, reflection, fresnel);
#ifdef DIM_OVERWORLD
        // Sun glitter. Waves finer than a pixel and distant water widen the highlight instead of breaking it into
        // single sparkling pixels; the peak is capped for the same reason.
        vec3 l = lightDirection();
        vec3 glitterLight = directLightColor();
        // A low sun lays a path of glints across the water towards it, in the colour of its disc, which stays bright
        // at the horizon while its light on the land fades out.
        vec3 sunNow = sunDirection();
        float sunPath = smoothstep(-0.01, 0.02, sunNow.y) * (1.0 - smoothstep(0.1, 0.3, sunNow.y));
        if (sunPath > 0.0) {
            l = sunNow;
            glitterLight = max(glitterLight, lowSunGlare() * 5.0);
        }
        // The low sun's path is a broad band of glints, not a thin line.
        float roughness = 0.06 + min(normalSpread * 1.5, 0.2) + 0.06 * smoothstep(48.0, 400.0, surfaceDist)
                + 0.07 * sunPath;
        float spec = ggxSpecular(worldNormal, -normalize(surfacePlayer), l, roughness);
        // A sun at the horizon meets the water at a grazing angle: the glints come from the wave sides turned to it,
        // not from the mean surface (its n.l alone put out the whole path).
        spec = mix(spec, spec / max(saturate(dot(worldNormal, l)), 1e-3) * 0.4, sunPath);
        spec = min(spec, 6.0) * discClarity();
        result += glitterLight * spec * smoothstep(0.5, 0.9, sky) * cloudShadow(surfacePlayer, l);
#endif
    }
#endif

    if (runningFoam > 0.0 && isEyeInWater == 0 && !puddle) {
        // Streams and waterfalls: white, broken water lit by the sky and the sun; on still water the faint light
        // streaks of the game's water texture.
#ifdef DIM_OVERWORLD
        vec3 foamLight = (ambientLightColor() + directLightColor() * saturate(dot(worldNormal, lightDirection()))) / PI * sky;
#else
        vec3 foamLight = vec3(0.05);
#endif
        foamLight = vanillaLightResponse(foamLight + WATER_DARK_LIGHT) + blockGlow * 0.8;
        foamLight = max(foamLight, vec3(luminance(below) * 1.2));
        // Streaks are water stirred up, a little of its colour in them, not white paint (a low sun made them beige).
        vec3 tintColor = srgbToLinear(tint);
        foamLight *= mix(vec3(1.0), tintColor / max(max(tintColor.r, max(tintColor.g, tintColor.b)), 1e-3), 0.3);
        float foam = running && !falling ? max(runningFoam - 3.0 / 15.0, 0.0) : runningFoam;
        if (!running) {
            // The still water sheen thins out with distance instead of ending at a line.
            foam *= 1.0 - smoothstep(16.0, 48.0, surfaceDist);
        }
        result = mix(result, foamLight * 0.85, foam * 0.75);
    }

#ifdef WATER_FOAM
    // Whitecaps on deep open water in a storm. (A line of foam where the water was a few tenths of a block deep is gone:
    // in the game that depth hardly exists, it came from looking at a wall just under the surface, so the foam slid
    // and flickered with the view.)
    if (isEyeInWater == 0 && worldNormal.y > 0.5 && !puddle) {
        float whitecaps = waterWhitecaps((surfacePlayer + cameraPosition).xz) * 0.45 * smoothstep(2.0, 6.0, depthBelow)
                * (1.0 - smoothstep(96.0, 240.0, surfaceDist));
        if (whitecaps > 0.0) {
#ifdef DIM_OVERWORLD
            vec3 foamLight = (ambientLightColor() + directLightColor() * saturate(lightDirection().y)) / PI * sky;
#else
            vec3 foamLight = vec3(0.05);
#endif
            foamLight = vanillaLightResponse(foamLight);
            result = mix(result, foamLight * 0.8, whitecaps);
        }
    }
#endif
    if (ringGlow > 0.0) {
#ifdef DIM_OVERWORLD
        vec3 ringLight = (ambientLightColor() + directLightColor() * 0.2) / PI * sky;
#else
        vec3 ringLight = vec3(0.05);
#endif
        result = mix(result, vanillaLightResponse(ringLight), ringGlow * 0.08);
    }
    return result;
}

vec3 lightShafts(vec2 uv, float noise) {
#if defined LIGHT_SHAFTS && defined DIM_OVERWORLD
    // From the sun on the bob-free sky (see viewBob()).
    vec3 lightView = skyView(shadowLightPosition);
    if (lightView.z >= 0.0 || isEyeInWater != 0) {
        return vec3(0.0);
    }
    vec2 lightUv = viewToScreen(lightView).xy;
    vec3 viewDir = normalize(screenToView(vec3(uv, 1.0)));
    // Kept close to the sun: a wide cone laid an even, milky veil over the land towards a low sun (haze, which the
    // pack does not want); the rays through the gaps are what should show.
    float facing = pow(saturate(dot(viewDir, normalize(lightView))), 7.0);
    if (facing < 0.002) {
        return vec3(0.0);
    }
    const int STEPS = LIGHT_SHAFT_STEPS;
    vec2 delta = (lightUv - uv) / float(STEPS);
    vec2 p = uv + delta * noise;
    float lit = 0.0;
    for (int i = 0; i < STEPS; i++) {
        if (all(greaterThanEqual(p, vec2(0.0))) && all(lessThanEqual(p, vec2(1.0))) && isSkyAt(p)) {
            lit += saturate(luminance(texture(colortex0, p).rgb) * 0.8);
        }
        p += delta;
    }
    lit /= float(STEPS);
    float eyeSky = float(eyeBrightnessSmooth.y) / 240.0;
    // Half neutral: the light scattered in the air is paler than the low sun itself (a saturated gold flooded the screen).
    vec3 light = directLightColor();
    // A sun right at the horizon lights almost nothing, but its rays through the clouds are at their best.
    light = max(light, lowSunGlare() * 8.0);
    light = mix(vec3(luminance(light)), light, 0.5);
    // Humid air shows the rays best: after a rain, and above all in a sun shower, the sun through the falling drops.
    float humid = 1.0 + 0.6 * afterRain() + 1.2 * sunShower() * rainStrength;
    // Less over the land than in the sky, and less with the sun low, where the land in front of it is dark and the
    // added light showed most as a veil.
    float overLand = isSkyAt(uv) ? 1.0 : 0.6;
    float lowSun = isSkyAt(uv) ? 1.0 : mix(0.55, 1.0, smoothstep(0.1, 0.4, lightDirection().y));
    return light * lit * facing * 0.025 * LIGHT_SHAFT_STRENGTH * eyeSky * (1.0 - overcast() * 0.8) * humid * overLand
            * lowSun;
#else
    return vec3(0.0);
#endif
}

#ifdef HEAT_SHIMMER
// Hot air over far land: the view wavers by about a pixel in thin rows that rise slowly, as over a road in summer.
// In the overworld only over hot, dry land at midday and only near the horizon, where the view grazes the ground
// (a mirage, not a wobbling sky); in the Nether over everything past about 20 blocks. Smooth waves, no noise.
vec2 heatShimmer(vec2 uv, float depth) {
#ifdef DIM_OVERWORLD
    float heat = biomeHot * outdoorShare() * (1.0 - rainStrength) * smoothstep(0.25, 0.6, sunDirection().y);
#elif defined DIM_NETHER
    float heat = 0.6;
#else
    float heat = 0.0;
#endif
    if (heat <= 0.0) {
        return vec2(0.0);
    }
    vec3 view = screenToView(vec3(uv, depth));
    float dist = depth >= 1.0 ? 1000.0 : length(view);
#ifdef DIM_OVERWORLD
    vec3 dir = mat3(gbufferModelViewInverse) * normalize(view);
    float band = smoothstep(0.16, 0.02, abs(dir.y + 0.03));
    float start = 28.0;
#else
    float band = 1.0;
    float start = 20.0;
#endif
    float w = heat * band * smoothstep(start, start * 3.0, dist);
    if (w <= 0.0) {
        return vec2(0.0);
    }
    float t = frameTimeCounter;
    float phase = uv.y * 170.0 - t * 3.2 + sin(uv.x * 23.0 + t * 0.9) * 1.8 + sin(uv.x * 57.0 - t * 1.7) * 0.7;
    // About 1.5 pixels at 1080p, the same share of the screen at any resolution.
    return vec2(sin(phase) * viewHeight / viewWidth, 0.35 * cos(phase * 0.6 + uv.x * 31.0)) * 0.0011 * w;
}
#endif

void main() {
    vec2 sceneUv = texcoord;
    float sceneDepth = texture(depthtex0, texcoord).r;
    // Iris draws the hands and the held item squeezed into depths 0.5 +- 0.5 x MC_HAND_DEPTH (0.125); the world reaches
    // that range only closer than a tenth of a block.
    bool hand = sceneDepth < 0.56;
#ifdef UNDERWATER_WOBBLE
    if (isEyeInWater == 1 && !hand) {
        // Under water the world sways slowly, as if seen through the moving water. The hand and the held item stay
        // still: swaying with it, the kelp behind them showed along their edges.
        float t = frameTimeCounter;
        sceneUv += vec2(sin(texcoord.y * 23.0 + t * 1.7), cos(texcoord.x * 19.0 + t * 1.3)) * 0.0016;
        sceneUv = clamp(sceneUv, vec2(0.001), vec2(0.999));
        if (texture(depthtex0, sceneUv).r < 0.56) {
            sceneUv = texcoord;
        }
    }
#endif
#ifdef HEAT_SHIMMER
    if (isEyeInWater == 0 && !hand) {
        vec2 shimmer = heatShimmer(texcoord, sceneDepth);
        if (shimmer != vec2(0.0)) {
            // Only far pixels are pulled in: near blocks and the hand never smear into the wavering distance.
            vec2 shimmerUv = clamp(texcoord + shimmer, vec2(0.001), vec2(0.999));
            float shimmerDepth = texture(depthtex0, shimmerUv).r;
            if (shimmerDepth >= 1.0 || length(screenToView(vec3(shimmerUv, shimmerDepth))) > 20.0) {
                sceneUv = shimmerUv;
            }
        }
    }
#endif
    vec3 color = texture(colortex0, sceneUv).rgb;
    float noise = dither(gl_FragCoord.xy);

    vec3 surfaceView = viewPosition(texcoord, false);
    bool sky = isSkyAt(texcoord);

    // colortex0 already holds the clouds deferred1 drew in front of the opaque scene. Water, glass and fog belong to
    // the part of the pixel the clouds let through (seen from above, the sea and the land are below the clouds).
    float cloudTransmittance = texture(colortex2, texcoord).r;
    vec3 withClouds = color;

    vec4 waterData = texture(colortex4, texcoord);
    float normalSpread = length(fwidth(decodeWaterNormal(waterData.xy)));
    vec4 translucent = texture(colortex3, texcoord);
    vec4 particles = texture(colortex8, texcoord);
    // Anything drawn after the translucent terrain that passed the depth test is in front of the water and glass
    // behind it: the translucent hand (glass, ice, slime in hand), models some mods draw late (Punchy's first person
    // arms and body). The water and glass stay behind it. Particles and rain are see-through and
    // have their own layer: the water under them is still drawn.
    // Late means nearer than the opaque scene (depthtex1) as well as nearer than the vanilla translucents: without the
    // first test every plain opaque pixel (no translucent there, colortex10 = 1) counted as late and lost its gloss.
    bool drawnLater = hand || (sceneDepth < texture(depthtex1, texcoord).r - 2e-6
            && sceneDepth < texture(colortex10, texcoord).r - 2e-6 && particles.a <= 0.0);
    if (drawnLater) {
        waterData = vec4(0.5, 0.5, 0.0, 0.0);
        translucent = vec4(0.0);
    }
#ifdef GLOSSY_REFLECTIONS
    // Not on things drawn late: they may leave the gloss of the block behind them in colortex1.
    if (!isOpaqueSkyAt(texcoord) && waterData.w < 0.5 && isEyeInWater == 0 && !drawnLater) {
        color = glossyReflection(color, texcoord);
    }
#endif
    if (waterData.w > 0.5) {
        color = shadeWater(color, surfaceView, waterData, texcoord, normalSpread);
    }

    color = color * (1.0 - translucent.a) + translucent.rgb;
    // Seen from under water, the clouds are part of the world above the surface: they go through it like the sky.
    color = mix(withClouds, color, isEyeInWater == 1 ? 1.0 : cloudTransmittance);

    vec3 playerPos = mat3(gbufferModelViewInverse) * surfaceView;
    float dist = length(playerPos);
    if (isEyeInWater == 1) {
        // Underwater: light fades with distance, blue-green.
        float d = sky ? 48.0 : min(dist, 48.0);
        vec3 viewDir = playerPos / max(dist, 1e-4);
#ifdef DIM_OVERWORLD
        vec3 light = (ambientLightColor() * 0.6 + directLightColor() * 0.15) / PI * (float(eyeBrightnessSmooth.y) / 240.0);
#if defined WATER_CAUSTICS
        // Sunlight focused by the waves plays over the bottom and the walls around the swimmer.
        vec3 l = lightDirection();
        if (!sky && waterData.w < 0.5 && l.y > 0.05) {
            float skyHere = mod(floor(texture(colortex1, texcoord).z * 65535.0 + 0.5), 256.0) / 255.0;
            float depthHere = max(eyeWaterDepth() - playerPos.y, 0.0);
            vec2 entry = cameraPosition.xz + playerPos.xz + l.xz / l.y * depthHere;
            float caustics = waterCaustics(entry) * opaqueShadowAt(playerPos + l * 0.3) * exp(-0.1 * depthHere)
                    * smoothstep(0.3, 0.8, skyHere) * smoothstep(0.0, 0.1, sunDirection().y) * (1.0 - rainStrength)
                    * (1.0 - smoothstep(16.0, 40.0, dist));
            color *= 1.0 + caustics * 1.4;
        }
#endif
#else
        vec3 light = vec3(0.04);
#endif
        // Light comes from above: the water glows brighter looking up towards the surface and fades to a deep blue
        // looking down, and the deeper the swimmer, the darker it all gets.
        // A deep blue rather than a milky turquoise: the light shafts must stand out against it.
        light *= mix(0.35, 1.2, smoothstep(-0.6, 0.8, viewDir.y)) * exp(-0.06 * eyeWaterDepth());
        vec3 fogCol = light * vec3(0.018, 0.11, 0.2) + vec3(0.001, 0.004, 0.008);
        color = color * exp(-vec3(0.38, 0.09, 0.07) / WATER_CLARITY * d) + fogCol * (1.0 - exp(-d * 0.12 / WATER_CLARITY));
    } else if (isEyeInWater == 2) {
        color = mix(color, vec3(1.0, 0.3, 0.05) * 2.0, 1.0 - exp(-dist * 0.9));
    } else if (isEyeInWater == 3) {
        color = mix(color, vec3(0.75, 0.82, 0.9), 1.0 - exp(-dist * 0.7));
    } else if (!sky) {
#ifdef DISTANT_HORIZONS
        float renderDistance = max(far, float(dhRenderDistance));
#else
        float renderDistance = far;
#endif
        color = mix(color, applyFog(color, playerPos, renderDistance), cloudTransmittance);
    }
#ifdef DIM_NETHER
    else {
        // Beyond the loaded caverns the Nether is all haze (nothing draws a sky there).
        color = dimensionFogColor();
    }
#endif
    color = applyBlindnessFog(color, sky ? 1000.0 : dist);
#if defined DIM_OVERWORLD && defined VOLUMETRIC_LIGHT
    if (isEyeInWater == 1) {
        color += volumetricLight(texcoord);
    }
#endif
    // Motes in the air in front of the surface: dust, specks in the water, embers.
    if (!hand && isEyeInWater <= 1) {
        color += ambientMotes(playerPos / max(dist, 1e-4), sky ? 1e4 : dist);
    }
    color = color * (1.0 - particles.a) + particles.rgb;
    color += lightShafts(texcoord, noise);

#if DEBUG_VIEW == 1
    // Who drew each pixel: red = vanilla chunks, blue = Distant Horizons LODs, green = water shaded here.
    // Vanilla land red, vanilla water yellow, DH land blue, DH water cyan; magenta / white = vanilla and DH overlap.
    float fromVanilla = texture(depthtex0, texcoord).r < 1.0 ? 1.0 : 0.0;
    float fromDh = 0.0;
#ifdef DISTANT_HORIZONS
    fromDh = texture(dhDepthTex0, texcoord).r < 1.0 || texture(dhDepthTex1, texcoord).r < 1.0 ? 1.0 : 0.0;
#endif
    float isWater = waterData.w > 0.5 ? 1.0 : 0.0;
    color = vec3(luminance(color) * 0.3) + vec3(fromVanilla, isWater, fromDh) * 0.5;
#endif

    color = finiteColor(color);
    outColor = vec4(color, 1.0);
    outBloom = vec4(color, 1.0);
}
