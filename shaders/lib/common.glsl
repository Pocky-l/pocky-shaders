// Shared uniforms and small helpers. Included first by every program.

#include "/settings.glsl"

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferProjection;
uniform mat4 gbufferProjectionInverse;
uniform mat4 gbufferPreviousModelView;
uniform mat4 shadowModelView;
uniform mat4 shadowProjection;

uniform vec3 cameraPosition;
uniform vec3 sunPosition;
uniform vec3 moonPosition;
uniform vec3 shadowLightPosition;
uniform vec3 skyColor;
uniform vec3 fogColor;

uniform float frameTimeCounter;
uniform float rainStrength;
uniform float wetness;
uniform float thunderStrength;
// Custom uniform (shaders.properties): 1 while it snows at the camera instead of raining, eased over a few seconds.
uniform float snowWeather;
// 1 in swamps, 0.6 at rivers (custom uniform, shaders.properties): ground mist covers them.
uniform float mistBiome;
// The biome at the camera, each 0..1 and eased while walking from one biome to another (custom uniforms,
// shaders.properties): the mood of the land (grade() in tonemap.glsl, the light colours in prepare.fsh) and of caves.
uniform float biomeHot;         // hot, dry land: desert, badlands, savanna
uniform float biomeCold;        // cold land: taiga about a third, snowy land and peaks fully
uniform float biomeJungle;
uniform float biomeSwamp;       // swamps and mangrove swamps
uniform float biomeMushroom;
uniform float biomeDarkForest;
uniform float biomeCherry;
uniform float biomeTropical;   // warm and coastal land: beaches, the sea, jungle, savanna, desert, badlands
uniform float biomeMangrove;
uniform float deepDark;
uniform float lushCaves;
// Iris: a lightning bolt relative to the camera, w = 1 while one exists.
uniform vec4 lightningBoltPosition;
uniform float viewWidth;
uniform float viewHeight;
uniform float near;
uniform float far;
uniform float nightVision;
uniform float blindness;
uniform float darknessFactor;
uniform float screenBrightness;

uniform int worldTime;
uniform int worldDay;
uniform int moonPhase;
uniform int isEyeInWater;
uniform int heldBlockLightValue;
uniform int heldBlockLightValue2;
uniform int frameCounter;

uniform ivec2 eyeBrightnessSmooth;

float saturate(float x);
float hash12(vec2 p);
float valueNoise(vec2 p);

// Vanilla's wetness; everything else reads "wetness", which becomes Petrichor's when it is linked (modweather.glsl).
float vanillaWetness() { return wetness; }
#define wetness modWetness()
#include "/lib/modweather.glsl"

const float PI = 3.14159265;

// Material ids written to the gbuffers (stored as id / 255).
const int MAT_DEFAULT = 0;
const int MAT_PLANT = 1;
const int MAT_LEAVES = 2;
const int MAT_EMISSIVE = 3;
const int MAT_WATER = 4;
const int MAT_GLASS = 5;
const int MAT_ENTITY = 6;
const int MAT_HAND = 7;
const int MAT_PARTICLE = 8;

// block.properties ids (mc_Entity.x); modded blocks join them through block tags there.
const int ID_PLANT = 10001;         // single-block plants: grass, flowers, saplings, crops
const int ID_PLANT_LOWER = 10002;   // lower half of tall plants
const int ID_PLANT_UPPER = 10003;   // upper half of tall plants
const int ID_LEAVES = 10004;
const int ID_VINE = 10005;          // hanging plants: vines, glow lichen, cave vines
const int ID_LILY = 10006;          // lily pads and other plants floating on water
const int ID_EMISSIVE = 10010;      // blocks that emit light
const int ID_EMISSIVE_PLANT = 10011;
const int ID_WATER = 10020;
const int ID_FLOWING_WATER = 10024;
const int ID_ICE = 10021;
const int ID_GLASS = 10022;
const int ID_LAVA = 10023;
const int ID_METAL = 10030;         // iron, gold, netherite, fresh copper: blocks and metal parts
const int ID_PATINA = 10031;        // weathered and oxidized copper
const int ID_POLISHED = 10032;      // polished stone, quartz, concrete, glazed terracotta, obsidian
const int ID_GEM = 10033;           // diamond, emerald, amethyst, lapis, redstone blocks
const int ID_GROUND = 10034;        // dirt, sand, gravel, snow, wool: matte through and through

// How a block's surface takes the light: x roughness (0 = mirror, 1 = chalk), y reflectance at normal incidence (F0
// of a dielectric; for a metal the strength of its own coloured reflection), z 1 for metals. The game's textures were
// painted for flat, matte light, so even the shiny blocks stay well short of a real mirror: they catch the sun and
// show the sky and the world faintly, the rest of them keeps its vanilla look.
vec3 blockFinish(int id) {
    if (id == ID_METAL) {
        return vec3(0.42, 0.65, 1.0);
    }
    if (id == ID_PATINA) {
        return vec3(0.72, 0.25, 1.0);
    }
    if (id == ID_POLISHED) {
        return vec3(0.32, 0.04, 0.0);
    }
    if (id == ID_GEM) {
        return vec3(0.26, 0.07, 0.0);
    }
    if (id == ID_GROUND) {
        return vec3(1.0, 0.0, 0.0);
    }
    // Stone, wood, bricks and the rest: rough and matte.
    return vec3(0.9, 0.02, 0.0);
}

// Reflection data for the composite pass in the fourth channel of colortex1: how strongly the surface mirrors its
// surroundings (0..1, 8 bits), its roughness (7 bits) and whether it is a metal (its reflection takes its colour).
float encodeGloss(float weight, float roughness, float metal) {
    return (floor(saturate(weight) * 255.0 + 0.5) * 256.0 + floor(saturate(roughness) * 127.0 + 0.5)
            + step(0.5, metal) * 128.0) / 65535.0;
}

vec3 decodeGloss(float data) {
    float v = floor(data * 65535.0 + 0.5);
    float low = mod(v, 256.0);
    return vec3(floor(v / 256.0) / 255.0, mod(low, 128.0) / 127.0, step(128.0, low));
}

// Beyond these distances (blocks) effects nobody can make out are skipped.
const float ANIMATION_DISTANCE = 64.0;
const float DETAIL_DISTANCE = 64.0;

float saturate(float x) { return clamp(x, 0.0, 1.0); }
vec2 saturate(vec2 x) { return clamp(x, 0.0, 1.0); }
vec3 saturate(vec3 x) { return clamp(x, 0.0, 1.0); }

// A NaN or infinite colour (one bad pixel of any program or mod; RGBA16F overflows to infinity above 65504) must never
// reach the bloom: the mip chain spreads it over every mip texel around it and it showed as black squares up to
// 128 pixels across, here and there while moving. Bad channels become 0, the rest stays within half float range.
vec3 finiteColor(vec3 c) {
    bvec3 bad = bvec3(isnan(c.x) || isinf(c.x), isnan(c.y) || isinf(c.y), isnan(c.z) || isinf(c.z));
    return clamp(mix(c, vec3(0.0), bad), 0.0, 60000.0);
}
vec4 saturate(vec4 x) { return clamp(x, 0.0, 1.0); }
float sqr(float x) { return x * x; }

// How dark the weather is: a thunderstorm in rain is dark; the same weather in snow is a blizzard, a bright white-out.
float stormDarkness() { return thunderStrength * (1.0 - snowWeather); }

// The game's Brightness option (0 = Moody, 0.5 = default, 1 = Bright) as a factor on the darkest light: like vanilla
// it lifts dark places, from about half to about twice the default.
float brightnessLift() { return mix(0.5, 2.0, screenBrightness) / 1.25; }

// How far a surface is from the sky by its sky light (0..1): 1 in caves and shut rooms, 0 from half sky light up.
float caveShare(float skyLight) { return 1.0 - smoothstep(0.0, 0.5, skyLight); }

// How much the eye is out under the sky (0 in caves and houses), from the smoothed sky light at the eye.
float outdoorShare() { return smoothstep(0.35, 0.8, float(eyeBrightnessSmooth.y) / 240.0); }

// The grade of the biome around the camera, out under the sky only (in caves and houses the place's own light
// decides): x = extra warmth in WARMTH units, yzw = white balance. A touch each - noon stays near the game's colours.
vec4 biomeMood() {
    float o = outdoorShare();
    float warmth = (0.7 * biomeHot + 0.3 * biomeCherry - 0.4 * biomeCold - 0.3 * biomeSwamp) * o;
    vec3 balance = mix(vec3(1.0), vec3(0.993, 1.0, 1.015), biomeCold * o);
    balance *= mix(vec3(1.0), vec3(0.99, 1.012, 0.985), biomeJungle * o);
    balance *= mix(vec3(1.0), vec3(0.995, 1.01, 0.95), biomeSwamp * o);
    balance *= mix(vec3(1.0), vec3(1.015, 0.985, 1.025), biomeMushroom * o);
    balance *= mix(vec3(1.0), vec3(0.985, 1.005, 0.995), biomeDarkForest * o);
    balance *= mix(vec3(1.0), vec3(1.01, 0.99, 1.0), biomeCherry * o);
    return vec4(warmth, balance);
}

// Saturation change of the biome's grade (0 = none): lush jungle and dreamy mushroom fields fuller, a swamp, the dark
// forest, cold land and the soft cherry grove a little muted.
float biomeSaturation() {
    return (0.04 * biomeHot + 0.07 * biomeJungle + 0.05 * biomeMushroom - 0.09 * biomeSwamp - 0.04 * biomeDarkForest
            - 0.03 * biomeCold - 0.02 * biomeCherry) * outdoorShare();
}

// How vivid this sunrise or sunset is (0 natural .. 1.5): the option, at its full strength over warm land, beaches
// and the sea, a little calmer over temperate land and calmer still in cold lands.
float sunsetVividness() {
    float warm = max(biomeTropical, biomeMangrove);
    return SUNSET_VIVIDNESS * mix(0.7, 1.0, warm) * (1.0 - 0.45 * biomeCold);
}

// Exposure of the biome's light: the bright, clear desert a touch brighter, a swamp and the dark forest heavier.
float biomeExposure() {
    return 1.0 + (0.03 * biomeHot - 0.1 * biomeSwamp - 0.08 * biomeDarkForest) * outdoorShare();
}

// How clearly the sun (or moon) disc itself shows: highlights mirror the disc, and behind a rain or storm deck there is
// none to mirror - only the dim light that comes through the clouds, which lights surfaces but makes no glints.
float discClarity() { return (1.0 - overcast()) * (1.0 - thunderStrength); }

// 1 in the morning half of the day (midnight to noon: sunrise), 0 in the evening half (sunset). worldTime 0 is 6:00.
float morning() {
    return (worldTime >= 18000 || worldTime < 6000) ? 1.0 : 0.0;
}

// Sine of the sun's elevation (world space).
float sunElevation() {
    return normalize(mat3(gbufferModelViewInverse) * sunPosition).y;
}

// The dawn haze: about an in-game hour around sunrise (6:00, worldTime 0) it builds up, lies over the whole world and
// clears again, all smoothly. Rain brings its own fog instead.
float dawnHaze() {
    float ticks = mod(float(worldTime) + 1000.0, 24000.0) - 1000.0;
    return smoothstep(-750.0, -300.0, ticks) * (1.0 - smoothstep(250.0, 750.0, ticks)) * (1.0 - rainStrength);
}

// How many blocks of water lie above the eye while under water, from the sky light that reaches it (water dims the
// sky light by one level per block).
float eyeWaterDepth() {
    return (1.0 - float(eyeBrightnessSmooth.y) / 240.0) * 15.0;
}

// How hard it snows (0 in rain).
float snowfall() { return rainStrength * snowWeather; }
float luminance(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }

vec3 projectAndDivide(mat4 m, vec3 p) {
    vec4 h = m * vec4(p, 1.0);
    return h.xyz / h.w;
}

// The two small turns of the walking bob, in view space. With a shader pack Iris and Oculus move the bob into
// gbufferModelView = shift * roll * pitch * camera (vanilla GameRenderer.bobView, the same on 1.20.1 - 26.x). Both turns
// are rebuilt from the shift, which holds sin(phase) * bob * 0.5 and -|cos(phase) * bob|; the sign of the cosine comes
// from the way the sideways shift moves (the phase runs backwards while walking).
mat3 viewBob() {
    vec2 shift = gbufferModelView[3].xy;
    // Anything larger is not the bob (it never goes past 0.05 sideways, 0.1 down): leave the view as it is.
    if (abs(shift.x) > 0.06 || abs(shift.y) > 0.12) {
        return mat3(1.0);
    }
    float sinBob = 2.0 * shift.x;
    float cosBob = shift.x - gbufferPreviousModelView[3].x > 0.0 ? shift.y : -shift.y;
    float roll = radians(3.0 * sinBob);
    float pitch = radians(5.0 * abs(cosBob * cos(0.2) + sinBob * sin(0.2)));
    float cr = cos(roll), sr = sin(roll), cp = cos(pitch), sp = sin(pitch);
    return mat3(cr, sr, 0.0, -sr, cr, 0.0, 0.0, 0.0, 1.0) * mat3(1.0, 0.0, 0.0, 0.0, cp, sp, 0.0, -sp, cp);
}

// The world is drawn by a steady camera: the head moves with the walking bob, the gaze does not turn with it. With the
// turns the sky, the horizon and far hills swung with every step; taking them out of the sky alone made the land jump
// against a still sky. The shift stays: near things still move a little, far ones stay put.
// steadyView: where a view position (as gbufferModelView gives it) is drawn. bobbedView: back.
vec3 steadyView(vec3 viewPos) {
    vec3 shift = gbufferModelView[3].xyz;
    return shift + transpose(viewBob()) * (viewPos - shift);
}

vec3 bobbedView(vec3 steadyPos) {
    vec3 shift = gbufferModelView[3].xyz;
    return shift + viewBob() * (steadyPos - shift);
}

// Screen position to view position and back, through the steady camera.
vec3 screenToView(vec3 screenPos) {
    return bobbedView(projectAndDivide(gbufferProjectionInverse, screenPos * 2.0 - 1.0));
}

vec3 viewToScreen(vec3 viewPos) {
    return projectAndDivide(gbufferProjection, steadyView(viewPos)) * 0.5 + 0.5;
}

float linearizeDepth(float depth) {
    return (2.0 * near * far) / (far + near - (depth * 2.0 - 1.0) * (far - near));
}

// Octahedral normal encoding into [0, 1]^2.
vec2 encodeNormal(vec3 n) {
    n /= abs(n.x) + abs(n.y) + abs(n.z);
    vec2 e = n.z >= 0.0 ? n.xy : (1.0 - abs(n.yx)) * vec2(n.x >= 0.0 ? 1.0 : -1.0, n.y >= 0.0 ? 1.0 : -1.0);
    return e * 0.5 + 0.5;
}

vec3 decodeNormal(vec2 e) {
    e = e * 2.0 - 1.0;
    vec3 n = vec3(e, 1.0 - abs(e.x) - abs(e.y));
    float t = saturate(-n.z);
    n.xy += vec2(n.x >= 0.0 ? -t : t, n.y >= 0.0 ? -t : t);
    return normalize(n);
}

// Interleaved gradient noise: cheap per-pixel dither that varies smoothly between frames.
float dither(vec2 fragCoord) {
    return fract(52.9829189 * fract(dot(fragCoord + float(frameCounter % 64) * 5.588238, vec2(0.06711056, 0.00583715))));
}

float hash12(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

float hash13(vec3 p3) {
    p3 = fract(p3 * 0.1031);
    p3 += dot(p3, p3.zyx + 31.32);
    return fract((p3.x + p3.y) * p3.z);
}

float valueNoise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    float a = hash12(i);
    float b = hash12(i + vec2(1.0, 0.0));
    float c = hash12(i + vec2(0.0, 1.0));
    float d = hash12(i + vec2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// Water normal, foam and block light in two 16-bit channels of colortex4: each channel holds 11 bits of the octahedral
// normal, 2 bits of the 4-bit foam amount and 3 bits of the 6-bit block light (both 0..1). Block light needs the finer
// steps: with 4 bits the glow of a lamp in the water broke into hard bands.
vec2 encodeWaterNormal(vec3 n, float foam, float block) {
    vec2 q = floor(encodeNormal(n) * 2047.0 + 0.5);
    float f = floor(saturate(foam) * 15.0 + 0.5);
    float b = floor(saturate(block) * 63.0 + 0.5);
    vec2 fb = vec2(floor(f / 4.0), f - floor(f / 4.0) * 4.0);
    vec2 bb = vec2(floor(b / 8.0), b - floor(b / 8.0) * 8.0);
    return (q * 32.0 + fb * 8.0 + bb) / 65535.0;
}

vec3 decodeWaterNormal(vec2 data) {
    vec2 v = floor(data * 65535.0 + 0.5);
    return decodeNormal(floor(v / 32.0) / 2047.0);
}

float decodeWaterFoam(vec2 data) {
    vec2 v = floor(data * 65535.0 + 0.5);
    vec2 bits = floor((v - floor(v / 32.0) * 32.0) / 8.0);
    return (bits.x * 4.0 + bits.y) / 15.0;
}

float decodeWaterBlockLight(vec2 data) {
    vec2 v = floor(data * 65535.0 + 0.5);
    vec2 bits = v - floor(v / 8.0) * 8.0;
    return (bits.x * 8.0 + bits.y) / 63.0;
}

// Water tint and sky light packed into one 16-bit channel (4 bits each) of colortex4.
float packWater(vec3 tint, float sky) {
    vec4 q = floor(saturate(vec4(tint, sky)) * 15.0 + 0.5);
    return (q.r * 4096.0 + q.g * 256.0 + q.b * 16.0 + q.a) / 65535.0;
}

vec3 srgbToLinearApprox(vec3 c) {
    return c * c;
}

vec3 linearToSrgb(vec3 c) {
    vec3 lo = c * 12.92;
    vec3 hi = 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055;
    return mix(hi, lo, step(c, vec3(0.0031308)));
}

vec3 srgbToLinear(vec3 c) {
    vec3 lo = c / 12.92;
    vec3 hi = pow((c + 0.055) / 1.055, vec3(2.4));
    return mix(hi, lo, step(c, vec3(0.04045)));
}
