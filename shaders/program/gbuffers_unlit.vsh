// Unlit programs: sky parts, block outline, glowing eyes, beacon beams, enchantment glint, block breaking, weather.

#include "/lib/common.glsl"

out vec2 texcoord;
out vec2 lightmap;
out vec4 vertexColor;

void main() {
    texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    lightmap = saturate(((gl_TextureMatrix[1] * gl_MultiTexCoord1).xy - 1.0 / 32.0) * 16.0 / 15.0);
    vertexColor = gl_Color;
#if defined PROG_SKYBASIC || defined PROG_SKYTEXTURED
    // Sun, moon and stars on the bob-free sky, like the sky behind them (see viewBob()). The sky is drawn around the
    // camera, so its only shift is the bob's own, which does not move anything infinitely far either.
    vec3 viewPos = skyView(mat3(gl_ModelViewMatrix) * gl_Vertex.xyz);
    gl_Position = gl_ProjectionMatrix * vec4(viewPos, 1.0);
#else
    gl_Position = ftransform();
#endif
}
