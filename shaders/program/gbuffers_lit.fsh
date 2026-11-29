// Fragment shader of every lit opaque gbuffers program, see gbuffers_lit.vsh.

#include "/lib/common.glsl"
#include "/lib/atmosphere.glsl"
#ifdef DIM_OVERWORLD
uniform sampler2D colortex7;
#include "/lib/sky.glsl"
#define CLOUD_LOOKUP
#include "/lib/clouds.glsl"
#define SHADOW_LOOKUP
#include "/lib/shadow.glsl"
#endif
#include "/lib/lighting.glsl"

uniform sampler2D gtexture;
uniform float alphaTestRef;
#if defined PROG_ENTITIES
uniform vec4 entityColor;
#endif

in vec2 texcoord;
in vec2 lightmap;
in vec4 vertexColor;
in vec3 playerPos;
in vec3 worldNormal;
flat in int material;
flat in float emissive;
flat in int lava;
flat in vec3 finish;
flat in vec4 spriteBounds;

#if defined PROG_TERRAIN && defined GENERATED_NORMALS
// Height of a texel of the block texture for the generated relief: its brightness - light texels stand out, dark
// cracks, gaps and joints sink in, the way the textures are painted. Transparent texels have none (-1).
float reliefHeight(vec2 texel) {
    vec4 c = texelFetch(gtexture, ivec2(spriteBounds.xy + mod(texel, spriteBounds.zw)), 0);
    return c.a < 0.1 ? -1.0 : luminance(c.rgb);
}

// The slope of the relief at the texel under uv, along the texture's u and v (central differences, wrapped inside
// the sprite so neighbouring sprites of the atlas never leak in). One value per texel: the light breaks up pixel by
// pixel like the texture itself instead of a smooth bump.
vec2 reliefSlope(vec2 uv) {
    vec2 t = floor(uv * vec2(textureSize(gtexture, 0)) - spriteBounds.xy);
    float h = reliefHeight(t);
    if (h < 0.0) {
        return vec2(0.0);
    }
    float l = reliefHeight(t - vec2(1.0, 0.0));
    float r = reliefHeight(t + vec2(1.0, 0.0));
    float d = reliefHeight(t - vec2(0.0, 1.0));
    float u = reliefHeight(t + vec2(0.0, 1.0));
    l = l < 0.0 ? h : l;
    r = r < 0.0 ? h : r;
    d = d < 0.0 ? h : d;
    u = u < 0.0 ? h : u;
    return vec2(r - l, u - d) * 0.5;
}
#endif

#if defined PROG_TERRAIN && SHADOW_STYLE == 1
// Position of the centre of the texture texel this fragment belongs to (found through the screen-space derivatives of
// the position and the texture coordinate, exact within a flat triangle). Shadows looked up there are pixelated like
// the textures and stay attached to them: on a swaying grass blade or leaf the pixel pattern moves with it instead of
// flickering. Taken outside any branch (derivatives).
vec3 texelCentre(vec3 pos, vec2 uv) {
    vec2 size = vec2(textureSize(gtexture, 0));
    vec2 t = uv * size;
    vec2 delta = floor(t) + 0.5 - t;
    vec2 tx = dFdx(t);
    vec2 ty = dFdy(t);
    vec3 px = dFdx(pos);
    vec3 py = dFdy(pos);
    float det = tx.x * ty.y - tx.y * ty.x;
    if (abs(det) < 1e-8) {
        return pos;
    }
    float a = (delta.x * ty.y - delta.y * ty.x) / det;
    float b = (tx.x * delta.y - tx.y * delta.x) / det;
    vec3 offset = a * px + b * py;
    // Grazing views: the derivatives get unreliable, a texel is never this far off.
    return dot(offset, offset) < 0.04 ? pos + offset : pos;
}
#endif

#if defined PROG_TEXTURED
// Particles go to their own layer, laid over the finished scene at the end of composite: drawn straight into the
// scene, the water shading there treated smoke in front of a river as part of the riverbed and the water showed
// through it.
/* RENDERTARGETS: 8 */
layout(location = 0) out vec4 outColor;
#else
/* RENDERTARGETS: 0,1 */
layout(location = 0) out vec4 outColor;
layout(location = 1) out vec4 outData;
#endif

void main() {
    // Not named "tex": Colorwheel renames that identifier everywhere (an old Iris name of the block texture).
    vec4 sampled = texture(gtexture, texcoord);
#if defined PROG_TERRAIN && SHADOW_STYLE == 1
    vec3 shadowPos = texelCentre(playerPos, texcoord);
#else
    vec3 shadowPos = playerPos;
#endif
    vec2 light = lightmap;
#if defined PROG_COLORWHEEL
    // The Flywheel material decides colour, light, cutout and the hurt/white flash; its ambient occlusion is already
    // in the colour.
    vec4 color;
    vec2 materialLight;
    float materialAo;
    vec4 overlay;
    clrwl_computeFragment(sampled, color, materialLight, materialAo, overlay);
    color.rgb = mix(color.rgb, overlay.rgb, overlay.a);
    light = saturate((materialLight - 1.0 / 32.0) * 16.0 / 15.0);
    float ao = 1.0;
#else
#if defined PROG_TERRAIN
    // separateAo: the vertex alpha carries vanilla ambient occlusion instead of transparency.
    vec4 color = vec4(sampled.rgb * vertexColor.rgb, sampled.a);
    float ao = vertexColor.a;
#else
    vec4 color = sampled * vertexColor;
    float ao = 1.0;
#endif
    if (color.a < alphaTestRef) {
        discard;
    }
#endif
#if defined PROG_ENTITIES
    color.rgb = mix(color.rgb, entityColor.rgb, entityColor.a);
#endif

    vec3 n = normalize(worldNormal);
    if (!gl_FrontFacing && material != MAT_PARTICLE) {
        n = -n;
    }
    vec3 faceNormal = n;
#if defined PROG_TERRAIN && defined GENERATED_NORMALS
    // Generated normals: the texture's own relief tilts the normal texel by texel, so stone, dirt, wood and bricks
    // take the light like rough, grainy surfaces instead of smooth painted plastic. The texture directions in the
    // world come from the derivatives of position and texture coordinate (taken outside any branch).
    vec3 dpx = dFdx(playerPos);
    vec3 dpy = dFdy(playerPos);
    vec2 duvx = dFdx(texcoord);
    vec2 duvy = dFdy(texcoord);
    float reliefFade = (1.0 - smoothstep(16.0, 40.0, length(playerPos))) * GENERATED_NORMAL_STRENGTH;
    if (spriteBounds.z > 0.0 && reliefFade > 0.0) {
        vec3 px = cross(dpy, n);
        vec3 py = cross(n, dpx);
        vec3 tangent = px * duvx.x + py * duvy.x;
        vec3 bitangent = px * duvx.y + py * duvy.y;
        float scale = inversesqrt(max(max(dot(tangent, tangent), dot(bitangent, bitangent)), 1e-20));
        vec2 slope = reliefSlope(texcoord) * 2.5 * reliefFade;
        // Shiny blocks are smooth: only a hint of relief, or their highlights and reflections broke into noise.
        slope *= mix(1.0, 0.35, 1.0 - smoothstep(0.3, 0.6, finish.x));
        n = normalize(n - (tangent * slope.x + bitangent * slope.y) * scale);
    }
#endif

    Surface s;
    s.albedo = srgbToLinear(color.rgb);
    s.playerPos = playerPos;
    s.shadowPos = shadowPos;
    s.normal = n;
    s.faceNormal = faceNormal;
    s.lightmap = light;
    // Vanilla's corner occlusion is strong inside a canopy of full leaf blocks; squared, it turned tree crowns into
    // dark, flat masses.
    s.ao = material == MAT_LEAVES ? mix(1.0, ao, 0.6) : ao * ao;
#if defined PROG_TEXTURED
    // Some particles (modded ones especially) come without a usable sky light and turned black in the open: they are
    // never darker than the sky light around the player.
    s.lightmap.y = max(s.lightmap.y, float(eyeBrightnessSmooth.y) / 240.0);
#ifdef DIM_OVERWORLD
    // The game's rain splashes and drips are deep blue pixels: on the lighter water of the pack they showed as dark
    // blue squares all over a pond in the rain. Clear water like the rain streaks: most of the blue taken out, lighter.
    float drop = smoothstep(0.15, 0.35, s.albedo.b - max(s.albedo.r, s.albedo.g)) * rainStrength * (1.0 - snowWeather);
    s.albedo = mix(s.albedo, vec3(luminance(s.albedo)) * vec3(0.8, 0.9, 1.1) * 3.0, 0.65 * drop);
#endif
#endif
    s.material = material;
    setFinish(s, finish);

    vec3 lit = shade(s, frameLights(), dither(gl_FragCoord.xy));
    if (lava == 1) {
        // Molten rock lit by daylight looked like orange paint: it is almost all its own glow.
        lit = lit * 0.15 + lavaGlow(s.albedo, playerPos + cameraPosition);
    } else {
        // How much the texel outshines its texture: the coarsest mip level is the texture's average (with mipmaps off it
        // is the texel itself, and only known light blocks glow).
        vec3 average = textureLod(gtexture, texcoord, 4.0).rgb;
        float standOut = max(sampled.r, max(sampled.g, sampled.b)) / max(max(average.r, max(average.g, average.b)), 0.05);
        lit += emission(s.albedo, 3.0, material == MAT_EMISSIVE, standOut) * emissive;
    }

    outColor = vec4(finiteColor(lit), color.a);
#if !defined PROG_TEXTURED
    vec3 viewNormal = mat3(gbufferModelView) * faceNormal;
    float encoded = (float(material) * 256.0 + floor(light.y * 255.0 + 0.5)) / 65535.0;
    // Only glossy finishes are reflected in the composite pass.
    float glossy = finish.x < 0.6 && material != MAT_HAND ? 1.0 : 0.0;
    outData = vec4(encodeNormal(viewNormal), encoded, encodeGloss(finish.y * glossy, finish.x, finish.z));
#endif
}
