// Bloom tiles (only with BLOOM on): the scene (colortex5) shrunk into six
// tiles from 1/4 to 1/128 of the screen with a 13-tap filter (each tile from the mip twice its size), the layout in
// lib/bloomtiles.glsl. composite1.fsh enlarges them with a smooth bicubic filter: round, soft halos without the blocky
// squares and the shimmer that plain mip lookups gave around small lights.

#include "/lib/common.glsl"
#include "/lib/bloomtiles.glsl"

const bool colortex5MipmapEnabled = true;

uniform sampler2D colortex5;

in vec2 texcoord;

/* RENDERTARGETS: 12 */
layout(location = 0) out vec4 outTiles;

// The "13-tap" downsample: a 4x4 texel footprint of mip lod read with 13 bilinear lookups, weighted towards the
// centre (texel = one texel of that mip in screen uv).
vec4 downsample(vec2 uv, float lod, vec2 texel) {
    vec4 a = textureLod(colortex5, uv + texel * vec2(-2.0, 2.0), lod);
    vec4 b = textureLod(colortex5, uv + texel * vec2(0.0, 2.0), lod);
    vec4 c = textureLod(colortex5, uv + texel * vec2(2.0, 2.0), lod);
    vec4 d = textureLod(colortex5, uv + texel * vec2(-2.0, 0.0), lod);
    vec4 e = textureLod(colortex5, uv, lod);
    vec4 f = textureLod(colortex5, uv + texel * vec2(2.0, 0.0), lod);
    vec4 g = textureLod(colortex5, uv + texel * vec2(-2.0, -2.0), lod);
    vec4 h = textureLod(colortex5, uv + texel * vec2(0.0, -2.0), lod);
    vec4 i = textureLod(colortex5, uv + texel * vec2(2.0, -2.0), lod);
    vec4 j = textureLod(colortex5, uv + texel * vec2(-1.0, 1.0), lod);
    vec4 k = textureLod(colortex5, uv + texel * vec2(1.0, 1.0), lod);
    vec4 l = textureLod(colortex5, uv + texel * vec2(-1.0, -1.0), lod);
    vec4 m = textureLod(colortex5, uv + texel * vec2(1.0, -1.0), lod);
    return e * 0.125 + (a + c + g + i) * 0.03125 + (b + d + f + h) * 0.0625 + (j + k + l + m) * 0.125;
}

void main() {
    vec2 px = gl_FragCoord.xy;
    vec4 result = vec4(0.0);
#ifdef BLOOM
    for (int n = 0; n < BLOOM_TILES; n++) {
        vec2 local = px - tileOrigin(n);
        vec2 size = tileSize(n);
        if (all(greaterThanEqual(local, vec2(0.0))) && all(lessThan(local, size))) {
            float scale = tileScale(n);
            vec2 uv = local / (vec2(viewWidth, viewHeight) * scale);
            float lod = float(n + 1);
            result = downsample(clamp(uv, vec2(0.0), vec2(1.0)), lod, exp2(lod) / vec2(viewWidth, viewHeight));
            break;
        }
    }
#endif
    outTiles = max(result, vec4(0.0));
}
