// Pack options. Every "// [...]" list is an option Iris shows in the shader pack menu; profiles in
// shaders.properties set them together (Low / Medium / High / Ultra).

#define QUALITY 1 // [0 1 2 3]

// Lighting
#define SHADOWS
const int shadowMapResolution = 2048; // [1024 1536 2048 3072 4096]
const float shadowDistance = 192.0; // [96.0 128.0 160.0 192.0 256.0 320.0 384.0 512.0]
// Shadow casters are drawn into the shadow map only within the shadow distance (by default Iris draws every chunk of
// the render distance, all of it wasted beyond the shadow distance).
const float shadowDistanceRenderMul = 1.0;
// The shadow map stays fixed to the world and moves after the player only every 16 blocks: each move re-maps the shadow
// texels (the distortion is centred on the map), so with Iris' default 2 blocks crisp shadows jerked while walking,
// and following smoothly (0) made every edge and grass blade flicker as the texels slid under the world.
const float shadowIntervalSize = 16.0;
// 1 = crisp pixel shadows on the 1/16-block texel grid of the textures (cheap), 0 = soft filtered shadows.
#define SHADOW_STYLE 1 // [0 1]
#define SHADOW_SOFTNESS 1.0 // [0.5 0.75 1.0 1.5 2.0 3.0]
// Share of the sunlight that still reaches shaded places (0 = realistic dark shade).
#define SHADOW_LIGHT 0.1 // [0.0 0.1 0.2 0.3 0.4]
#define COLORED_SHADOWS
#define SSAO
#define SSAO_STRENGTH 1.0 // [0.5 0.75 1.0 1.25 1.5 2.0]
#define HANDHELD_LIGHT
#define SURFACE_SHEEN
// Blocks take the light by the relief of their own texture (texel by texel), not as flat painted faces.
#define GENERATED_NORMALS
#define GENERATED_NORMAL_STRENGTH 1.0 // [0.25 0.5 0.75 1.0 1.5 2.0]
// Polished stone, glazed blocks, gems and metals mirror the sky and the world around them.
#define GLOSSY_REFLECTIONS
#define BLOCK_LIGHT_WARMTH 1.0 // [0.0 0.5 1.0 1.5]
// How strongly bright light is compressed towards vanilla's light map (0 = physical light: a lime noon).
#define LIGHT_RESPONSE 0.75 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5]
#define AMBIENT_MIN 0.012 // [0.0 0.006 0.012 0.025 0.05]

// Nature
#define WAVING_PLANTS
#define WAVING_LEAVES
#define WIND_STRENGTH 1.0 // [0.25 0.5 0.75 1.0 1.25 1.5 2.0]
#define FOLIAGE_TRANSLUCENCY
#define WET_SURFACES
// Motes in the air: dust catching the sunlight, specks under water, embers in the Nether, dust in the End.
#define MOTES 1.0 // [0.0 0.5 1.0 1.5 2.0]

// Weather
// With Petrichor, Hoarfrost and Rustling Leaves installed the pack shows their weather: rain types, sun showers, wetness,
// lightning, snow kinds and blizzards, their wind (modweather.glsl). Off: vanilla weather only.
#define MOD_WEATHER
#define RAINBOWS
#define SNOW_SPARKLE
// Colour grading by weather: golden sun showers, the washed look after rain, crisp snow, a colourless white-out.
#define WEATHER_GRADING

// Water
#define WATER_REFLECTIONS 2 // [0 1 2]
#define WATER_REFRACTION
#define WATER_WAVE_STRENGTH 1.0 // [0.25 0.5 0.75 1.0 1.5 2.0]
#define WATER_CLARITY 1.0 // [0.5 0.75 1.0 1.5 2.0]
#define WATER_CAUSTICS
#define WATER_FOAM

// Sky
#define CLOUDS 2 // [0 1 2]
#define CLOUD_COVERAGE 1.0 // [0.5 0.75 1.0 1.25 1.5]
#define CLOUD_SIZE 1.6 // [1.0 1.3 1.6 2.0 2.5 3.0]
#define CLOUD_HEIGHT 1.5 // [1.0 1.25 1.5 2.0 2.5]
#define LIGHT_SHAFTS
// Columns of sunlight under water (uses the shadow map).
#define VOLUMETRIC_LIGHT
#define VOLUMETRIC_STRENGTH 1.0 // [0.25 0.5 0.75 1.0 1.5 2.0 3.0]
// Under water the view sways gently with the waves.
#define UNDERWATER_WOBBLE
#define LIGHT_SHAFT_STRENGTH 1.0 // [0.25 0.5 0.75 1.0 1.5 2.0]
#define FOG_DENSITY 1.0 // [0.0 0.25 0.5 0.75 1.0 1.5 2.0]
// How vivid sunrises and sunsets are: 0 = natural, 1 = rich tropical colours (strongest over warm land and the sea).
#define SUNSET_VIVIDNESS 1.0 // [0.0 0.25 0.5 0.75 1.0 1.25 1.5]
// Night sky: many small stars in many shades, the Milky Way, now and then a shooting star.
#define NIGHT_SKY
// The End's sky: slow violet and teal nebulae and stars over the game's End sky.
#define END_SKY
// Haze is off by default (the owner's choice); these bring back the morning mist and dawn haze, the distant veil and
// the banks of mist over low land.
//#define VALLEY_MIST
#define FAR_HAZE 0.0 // [0.0 0.5 1.0 1.5 2.0]
// Air perspective: far hills and forests fade softly into the colour of the sky (none within about 32 blocks).
#define AIR_HAZE 1.0 // [0.0 0.5 0.75 1.0 1.5 2.0]
// Hot air shimmers over far land in deserts, badlands and savannas at midday, and in the Nether.
#define HEAT_SHIMMER
#define LOW_HAZE 0.0 // [0.0 0.5 0.75 1.0 1.5 2.0]

// Post processing
// Off by default.
//#define BLOOM
#define BLOOM_STRENGTH 1.0 // [0.25 0.5 0.75 1.0 1.5 2.0]
#define LENS_FLARE
#define LENS_FLARE_STRENGTH 1.0 // [0.25 0.5 0.75 1.0 1.5 2.0]
#define EXPOSURE 1.0 // [0.6 0.8 1.0 1.2 1.4 1.6]
#define SATURATION 1.0 // [0.6 0.8 0.9 1.0 1.1 1.2 1.4]
#define WARMTH 1.0 // [0.0 0.5 1.0 1.5 2.0]
#define FXAA

// Debug: 1 = colour each pixel by who drew it (vanilla chunks / Distant Horizons / water).
#define DEBUG_VIEW 0 // [0 1]

// Iris lists a boolean option in its menu only when some file tests it with #ifdef (a "#if defined X && ..." test
// does not count, and several options are only tested that way). These empty tests make every one of them show.
#ifdef SHADOWS
#endif
#ifdef COLORED_SHADOWS
#endif
#ifdef SSAO
#endif
#ifdef HANDHELD_LIGHT
#endif
#ifdef SURFACE_SHEEN
#endif
#ifdef GENERATED_NORMALS
#endif
#ifdef GLOSSY_REFLECTIONS
#endif
#ifdef WAVING_PLANTS
#endif
#ifdef WAVING_LEAVES
#endif
#ifdef FOLIAGE_TRANSLUCENCY
#endif
#ifdef WET_SURFACES
#endif
#ifdef WATER_REFRACTION
#endif
#ifdef WATER_CAUSTICS
#endif
#ifdef WATER_FOAM
#endif
#ifdef LIGHT_SHAFTS
#endif
#ifdef VOLUMETRIC_LIGHT
#endif
#ifdef UNDERWATER_WOBBLE
#endif
#ifdef VALLEY_MIST
#endif
#ifdef BLOOM
#endif
#ifdef LENS_FLARE
#endif
#ifdef FXAA
#endif
#ifdef MOD_WEATHER
#endif
#ifdef RAINBOWS
#endif
#ifdef SNOW_SPARKLE
#endif
#ifdef WEATHER_GRADING
#endif
#ifdef HEAT_SHIMMER
#endif
#ifdef NIGHT_SKY
#endif
#ifdef END_SKY
#endif

const float sunPathRotation = -20.0; // [-40.0 -30.0 -20.0 -10.0 0.0 10.0 20.0 30.0 40.0]

#if QUALITY == 0
    #define VOLUMETRIC_STEPS 8
    #define SHADOW_SAMPLES 4
    #define SSAO_SAMPLES 4
    #define SSR_STEPS 0
    #define SKY_STEPS 6
    #define CLOUD_STEPS 10
    #define LIGHT_SHAFT_STEPS 8
    #define SS_SHADOW_STEPS 10
    #define SS_SHADOW_GROWTH 1.73
    #define MIST_STEPS 5
    #define MOTE_STEPS 12
    #define MOTE_RANGE 16.0
#elif QUALITY == 1
    #define VOLUMETRIC_STEPS 12
    #define SHADOW_SAMPLES 8
    #define SSAO_SAMPLES 6
    #define SSR_STEPS 16
    #define SKY_STEPS 8
    #define CLOUD_STEPS 14
    #define LIGHT_SHAFT_STEPS 12
    #define SS_SHADOW_STEPS 14
    #define SS_SHADOW_GROWTH 1.43
    #define MIST_STEPS 6
    #define MOTE_STEPS 20
    #define MOTE_RANGE 24.0
#elif QUALITY == 2
    #define VOLUMETRIC_STEPS 16
    #define SHADOW_SAMPLES 12
    #define SSAO_SAMPLES 8
    #define SSR_STEPS 24
    #define SKY_STEPS 10
    #define CLOUD_STEPS 20
    #define LIGHT_SHAFT_STEPS 16
    #define SS_SHADOW_STEPS 20
    #define SS_SHADOW_GROWTH 1.25
    #define MIST_STEPS 8
    #define MOTE_STEPS 24
    #define MOTE_RANGE 24.0
#else
    #define VOLUMETRIC_STEPS 20
    #define SHADOW_SAMPLES 16
    #define SSAO_SAMPLES 12
    #define SSR_STEPS 32
    #define SKY_STEPS 12
    #define CLOUD_STEPS 28
    #define LIGHT_SHAFT_STEPS 20
    #define SS_SHADOW_STEPS 24
    #define SS_SHADOW_GROWTH 1.19
    #define MIST_STEPS 10
    #define MOTE_STEPS 30
    #define MOTE_RANGE 28.0
#endif
