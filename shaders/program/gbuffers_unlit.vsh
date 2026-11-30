// Unlit programs: sky parts, block outline, glowing eyes, beacon beams, enchantment glint, block breaking, weather.

#include "/lib/common.glsl"

uniform int renderStage;

out vec2 texcoord;
out vec2 lightmap;
out vec4 vertexColor;

void main() {
    texcoord = (gl_TextureMatrix[0] * gl_MultiTexCoord0).xy;
    lightmap = saturate(((gl_TextureMatrix[1] * gl_MultiTexCoord1).xy - 1.0 / 32.0) * 16.0 / 15.0);
    vertexColor = gl_Color;
    // Drawn by the steady camera (steadyView in common.glsl); the hand's enchantment glint keeps the hand's own bob.
    vec3 viewPos = (gl_ModelViewMatrix * gl_Vertex).xyz;
    if (renderStage != MC_RENDER_STAGE_HAND_SOLID && renderStage != MC_RENDER_STAGE_HAND_TRANSLUCENT) {
        viewPos = steadyView(viewPos);
    }
    gl_Position = gl_ProjectionMatrix * vec4(viewPos, 1.0);
}
