// Bloom from the bloom tiles (bloom_tiles.fsh), exposure that follows day, night and caves,
// lens flare, then tonemapping.

#include "/lib/common.glsl"
#include "/lib/atmosphere.glsl"
#include "/lib/tonemap.glsl"
#ifdef DIM_OVERWORLD
uniform sampler2D colortex7;
#include "/lib/sky.glsl"
#endif
#include "/lib/exposure.glsl"
#include "/lib/bloomtiles.glsl"

uniform sampler2D colortex0;
uniform sampler2D colortex12;
#if defined LENS_FLARE && defined DIM_OVERWORLD
#include "/lib/sun_view.glsl"
#endif

in vec2 texcoord;

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 outColor;

// Smooth (cubic B-spline) lookup of colortex12 at a position in pixels, from four bilinear lookups: a small tile
// enlarged this way stays round and soft instead of showing its pixels as squares.
vec4 tilesCubic(vec2 pos) {
    vec2 texel = 1.0 / vec2(viewWidth, viewHeight);
    pos -= 0.5;
    vec2 i = floor(pos);
    vec2 f = pos - i;
    vec2 f2 = f * f;
    vec2 f3 = f2 * f;
    vec2 w0 = (-f3 + 3.0 * f2 - 3.0 * f + 1.0) / 6.0;
    vec2 w1 = (3.0 * f3 - 6.0 * f2 + 4.0) / 6.0;
    vec2 w2 = (-3.0 * f3 + 3.0 * f2 + 3.0 * f + 1.0) / 6.0;
    vec2 w3 = f3 / 6.0;
    vec2 g0 = w0 + w1;
    vec2 g1 = w2 + w3;
    vec2 h0 = (i - 0.5 + w1 / g0) * texel;
    vec2 h1 = (i + 1.5 + w3 / g1) * texel;
    return g0.y * (g0.x * texture(colortex12, h0) + g1.x * texture(colortex12, vec2(h1.x, h0.y)))
            + g1.y * (g0.x * texture(colortex12, vec2(h0.x, h1.y)) + g1.x * texture(colortex12, h1));
}

// Tile n at a screen position, kept two pixels inside the tile (the gap around it is empty).
vec4 bloomTile(int n, vec2 uv) {
    vec2 origin = tileOrigin(n);
    vec2 pos = origin + uv * vec2(viewWidth, viewHeight) * tileScale(n);
    return tilesCubic(clamp(pos, origin + 2.0, origin + tileSize(n) - 2.0));
}

// The bloom of the scene, a wide soft glow from all six tiles.
vec3 bloom(vec2 uv) {
    vec3 sum = vec3(0.0);
    float weight = 0.0;
    for (int n = 0; n < BLOOM_TILES; n++) {
        vec4 s = bloomTile(n, uv);
        float w = 1.0 / (1.0 + float(n) * 0.35);
        sum += s.rgb * w;
        weight += w;
    }
    return sum / weight;
}

#if defined LENS_FLARE && defined DIM_OVERWORLD
// One reflection of the aperture: a soft disc with a slightly brighter rim.
float flareGhost(vec2 uv, vec2 centre, float radius, float aspect) {
    float d = length((uv - centre) * vec2(aspect, 1.0)) / radius;
    return smoothstep(1.0, 0.7, d) * (0.55 + 0.45 * d * d);
}

// Reflections of the sun inside the lens: a row of faint tinted ghosts along the line from the sun through the
// centre of the screen. Added after exposure, so it is as bright at sunset as
// at noon relative to the scene.
vec3 lensFlare(vec2 uv) {
    if (sunPosition.z >= 0.0 || isEyeInWater != 0) {
        return vec3(0.0);
    }
    vec2 sunUv;
    sunOnScreen(sunUv);
    float visible = sunVisibility(sunUv);
    if (visible <= 0.0) {
        return vec3(0.0);
    }
    float aspect = viewWidth / viewHeight;
    vec2 axis = 0.5 - sunUv;
    vec3 ghosts = vec3(1.0, 0.8, 0.55) * 0.5 * flareGhost(uv, sunUv + axis * 0.45, 0.02, aspect)
            + vec3(0.55, 0.9, 0.7) * 0.18 * flareGhost(uv, sunUv + axis * 0.75, 0.05, aspect)
            + vec3(0.75, 0.6, 1.0) * 0.25 * flareGhost(uv, sunUv + axis * 1.2, 0.035, aspect)
            + vec3(0.5, 0.7, 1.0) * 0.1 * flareGhost(uv, sunUv + axis * 1.45, 0.09, aspect)
            + vec3(1.0, 0.7, 0.4) * 0.15 * flareGhost(uv, sunUv + axis * 1.8, 0.06, aspect)
            + vec3(0.6, 0.8, 1.0) * 0.06 * flareGhost(uv, sunUv + axis * 2.1, 0.14, aspect);
    vec3 sun = sunDiscColor() / SUN_ILLUMINANCE;
    return ghosts * 0.12 * sun * visible * LENS_FLARE_STRENGTH;
}
#endif


void main() {
    vec3 color = texture(colortex0, texcoord).rgb;
#ifdef BLOOM
    // Underground lights glow into the dark air around them.
    float underground = 1.0 - smoothstep(0.0, 0.6, float(eyeBrightnessSmooth.y) / 240.0);
    // In the dark (night, a lamp-lit room, a cave) flames, lanterns and windows glow a little into the air around
    // them, as they do to an eye adapted to the dark.
    float dark = smoothstep(1.5, 2.3, sceneExposure());
    float amount = (0.025 + rainStrength * 0.03 + float(isEyeInWater == 1) * 0.08 + underground * 0.035 + dark * 0.02)
            * BLOOM_STRENGTH;
    color = mix(color, bloom(texcoord), amount);
#endif
    color *= sceneExposure();
#if defined LENS_FLARE && defined DIM_OVERWORLD
    color += lensFlare(texcoord);
#endif
    outColor = vec4(tonemap(color), 1.0);
}
