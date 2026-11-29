// Layout of the bloom tiles in colortex12: the scene shrunk to 1/4, 1/8 ... 1/128 of the screen (BLOOM_TILES of them),
// side by side along the bottom edge with a gap of 4 pixels. bloom_tiles.fsh writes them, composite1.fsh reads them.
// Needs common.
#ifndef BLOOMTILES_GLSL
#define BLOOMTILES_GLSL

const int BLOOM_TILES = 6;

float tileScale(int n) {
    return exp2(-float(n + 2));
}

// Lower left corner of tile n, in pixels.
vec2 tileOrigin(int n) {
    float x = 0.0;
    for (int i = 0; i < n; i++) {
        x += ceil(viewWidth * tileScale(i)) + 4.0;
    }
    return vec2(x, 0.0);
}

// Size of tile n in whole pixels.
vec2 tileSize(int n) {
    return ceil(vec2(viewWidth, viewHeight) * tileScale(n));
}

#endif
