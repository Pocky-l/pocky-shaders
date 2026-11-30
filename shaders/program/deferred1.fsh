// Applies ambient occlusion and far (screen-space) shadows to the opaque scene, draws the sky behind it and the clouds
// over both. The clouds' transmittance goes to colortex2: composite keeps the fog of the ground and the water below
// from covering clouds that are in front of them. (The clouds themselves stay here, so rain, particles and the hand,
// drawn after this pass, end up in front of them.)

#include "/lib/common.glsl"
#include "/lib/atmosphere.glsl"
#ifdef DIM_OVERWORLD
uniform sampler2D colortex7;
#include "/lib/sky.glsl"
#define CLOUD_LOOKUP
#include "/lib/clouds.glsl"
#endif
#include "/lib/nightsky.glsl"

uniform sampler2D colortex0;
uniform sampler2D colortex1;
uniform sampler2D colortex6;
uniform sampler2D depthtex0;
#ifdef DISTANT_HORIZONS
uniform sampler2D dhDepthTex0;
uniform mat4 dhProjectionInverse;
#endif

in vec2 texcoord;

/* RENDERTARGETS: 0,2 */
layout(location = 0) out vec4 outColor;
layout(location = 1) out vec4 outCloudTransmittance;

float blurredAo(float depth) {
    vec2 px = 1.0 / vec2(viewWidth, viewHeight);
    float center = linearizeDepth(depth);
    float sum = 0.0;
    float weight = 0.0;
    for (int x = -1; x <= 1; x++) {
        for (int y = -1; y <= 1; y++) {
            vec2 uv = texcoord + vec2(x, y) * px * 1.5;
            float d = linearizeDepth(texture(depthtex0, uv).r);
            float w = exp(-abs(d - center) / max(center * 0.03, 0.05));
            sum += texture(colortex6, uv).r * w;
            weight += w;
        }
    }
    return sum / max(weight, 1e-4);
}

// View-space depth (negative z) of the nearest opaque surface, vanilla or DH; very far when there is none.
float sceneViewZ(vec2 uv) {
    float d = texture(depthtex0, uv).r;
    if (d < 1.0) {
        return screenToView(vec3(uv, d)).z;
    }
#ifdef DISTANT_HORIZONS
    float dh = texture(dhDepthTex0, uv).r;
    if (dh < 1.0) {
        return projectAndDivide(dhProjectionInverse, vec3(uv, dh) * 2.0 - 1.0).z;
    }
#endif
    return -1e6;
}

#if defined SHADOWS && defined DIM_OVERWORLD
// Simplified shadows beyond the shadow map: march towards the light through the depth buffer.
// Catches hills, trees and buildings on screen, which is what makes distant land look solid.
float screenSpaceShadow(vec3 viewPos, vec3 viewLight, float noise) {
    // World-space steps (not scaled by the distance to the camera), so the shadows stay put when the camera moves.
    float stepLen = 0.6;
    vec3 p = viewPos + viewLight * stepLen * noise;
    // Fewer, longer steps on lower presets; the growth keeps the reach at about 200 blocks.
    const int STEPS = SS_SHADOW_STEPS;
    for (int i = 0; i < STEPS; i++) {
        p += viewLight * stepLen;
        stepLen *= SS_SHADOW_GROWTH;
        if (p.z > -near) {
            break;
        }
        vec4 clip = gbufferProjection * vec4(p, 1.0);
        vec2 uv = clip.xy / clip.w * 0.5 + 0.5;
        if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
            break;
        }
        float sceneZ = sceneViewZ(uv);
        float diff = sceneZ - p.z;
        // Something is in front of the ray point, and not so far in front that it is a separate object.
        if (diff > 0.05 * stepLen && diff < stepLen * 3.0 + 1.5) {
            vec2 edge = smoothstep(vec2(0.0), vec2(0.05), uv) * smoothstep(vec2(1.0), vec2(0.95), uv);
            return edge.x * edge.y;
        }
    }
    return 0.0;
}
#endif

#ifdef DIM_OVERWORLD
// Bright air right around the sun: forward scattering too narrow for the sky table to hold. A tight glow at the disc
// and a faint wide one, in the colour of the sun (gone behind a rain deck, like the disc).
vec3 sunGlow(vec3 dir, vec3 sunDir) {
    float a = acos(clamp(dot(dir, sunDir), -1.0, 1.0));
    // A low sun shines through a bright golden-white halo a few degrees wide (only in the sky: no haze over the land).
    // The wide, pale glow of the high sun turned into a creamy veil over half the sky at golden hour, and without any
    // halo the low sun vanished into the sunset colours.
    float low = 1.0 - smoothstep(0.05, 0.4, sunDir.y);
    vec3 c = sunDiscColor();
    return c * 0.12 * exp(-a / 0.05) + c * 0.02 * exp(-a / 0.3) * (1.0 - low);
}

// The low sun's halo, laid over the clouds as well (glare of the bright disc, as the eye sees it), in the sky only.
vec3 sunHalo(vec3 dir, vec3 sunDir) {
    float a = acos(clamp(dot(dir, sunDir), -1.0, 1.0));
    // A golden glow around the sun and a faint wide shine; for a sun a little higher up also a white core about four
    // degrees wide (the low disc is drawn bright enough by itself, see gbuffers_unlit). Close to the horizon the glow
    // is a saturated gold-orange, as in real sunsets: the pink and violet belong to the rest of the sky.
    float golden = 1.0 - smoothstep(0.02, 0.25, sunDir.y);
    vec3 glare = lowSunGlare() * mix(vec3(1.0), vec3(1.25, 0.82, 0.42), golden);
    float horizon = 1.0 - smoothstep(0.0, 0.08, sunDir.y);
    vec3 core = vec3(luminance(glare)) * mix(vec3(1.08, 1.0, 0.9), vec3(1.25, 0.95, 0.55), horizon);
    float coreShare = smoothstep(0.08, 0.3, sunDir.y);
    return core * 3.0 * coreShare * (1.0 - smoothstep(0.015, 0.06, a)) + glare * (mix(0.6, 1.6, golden)
            * exp(-a / 0.12) + mix(0.3, 0.5, horizon) * exp(-a / 0.4));
}
#endif

void main() {
    vec4 scene = texture(colortex0, texcoord);
    float depth = texture(depthtex0, texcoord).r;
    bool sky = depth >= 1.0;
#ifdef DISTANT_HORIZONS
    float dhDepth = texture(dhDepthTex0, texcoord).r;
    sky = sky && dhDepth >= 1.0;
#endif

    vec3 viewPos = screenToView(vec3(texcoord, sky ? 1.0 : depth));
#ifdef DISTANT_HORIZONS
    if (!sky && depth >= 1.0) {
        viewPos = projectAndDivide(dhProjectionInverse, vec3(texcoord, dhDepth) * 2.0 - 1.0);
    }
#endif

    vec3 color = scene.rgb;
    if (!sky) {
        vec4 data = texture(colortex1, texcoord);
        float encoded = data.z * 65535.0;
        int material = int(floor(encoded / 256.0 + 1e-3));
#ifdef SSAO
        if (depth < 1.0 && material != MAT_HAND) {
            // Under an overcast sky shapes come only from occlusion: a bit more of it in rain.
            color *= pow(blurredAo(depth), 1.0 + 0.5 * rainStrength);
        }
#endif
#if defined SHADOWS && defined DIM_OVERWORLD
        // Beyond the shadow map, darken the share of the colour that comes from direct light.
        vec3 playerPos = mat3(gbufferModelViewInverse) * viewPos + gbufferModelViewInverse[3].xyz;
        vec3 shadowClip = projectAndDivide(shadowProjection, (shadowModelView * vec4(playerPos, 1.0)).xyz);
        float farWeight = smoothstep(0.65, 0.95, max(abs(shadowClip.x), abs(shadowClip.y)));
        vec3 viewLight = normalize(shadowLightPosition);
        if (farWeight > 0.0 && material != MAT_HAND) {
            vec3 n = decodeNormal(data.xy);
            float skyLight = mod(encoded, 256.0) / 255.0;
            float ambient = luminance(ambientLightColor()) * skyLight * skyLight * 0.85 + AMBIENT_MIN;
            float direct = luminance(directLightColor()) * saturate(dot(n, viewLight)) * smoothstep(0.1, 0.45, skyLight);
            float ambientShare = ambient / max(ambient + direct, 1e-4);
            // Faces turned away from the light have nothing to lose: no march for them.
            if (ambientShare < 0.97) {
                float occluded = screenSpaceShadow(viewPos, viewLight, 0.5);
                // The shade keeps SHADOW_LIGHT of the sun, like the shadow map's.
                color *= mix(1.0, ambientShare, occluded * farWeight * (1.0 - SHADOW_LIGHT));
            }
        }
#endif
    }

    outCloudTransmittance = vec4(1.0);
#ifdef DIM_OVERWORLD
    // The sky and the clouds stay still while walking (see viewBob()).
    vec3 dir = normalize(skyViewToWorld(viewPos));
    float sceneDist = sky ? 1e6 : length(viewPos);
    vec3 sunDir = sunDirection();

    if (sky) {
        // Atmosphere behind the vanilla sun, moon and stars (drawn additively into colortex0).
        color = sampleSkyLut(dir, sunDir);
        color += rainbowRadiance(dir, sunDir, color) + sunGlow(dir, sunDir) + scene.rgb * (1.0 - overcast());
#ifdef NIGHT_SKY
        color += nightSky(dir, sunDir, 2.0 / (gbufferProjection[1][1] * viewHeight));
#endif
    }

#if CLOUDS > 0
    if (sky || cameraPosition.y > CLOUD_BOTTOM - 40.0 || dir.y > 0.0) {
        vec3 skyBehind = sampleSkyLut(vec3(dir.x, max(dir.y, 0.0), dir.z), sunDir);
        vec4 clouds = cloudLayers(dir, sceneDist, lightDirection(), directLightColor(), ambientLightColor(), skyBehind,
                CLOUD_STEPS);
        color = color * clouds.a + clouds.rgb;
        if (sky) {
            // Seen edge-on, the far clouds close the horizon into one veil and hid the setting sun entirely: a low
            // sun burns through them. Only around the sun and only when it is low: a high sun stays behind clouds.
            float low = 1.0 - smoothstep(0.08, 0.3, sunDir.y);
            float nearSun = smoothstep(0.93, 0.96, dot(dir, sunDir));
            color += scene.rgb * (1.0 - overcast()) * (1.0 - clouds.a) * low * nearSun;
            color += sunHalo(dir, sunDir);
        }
        outCloudTransmittance = vec4(clouds.a);
    }
#endif
#endif
#if defined DIM_END && defined END_SKY
    if (sky) {
        color += endSky(normalize(skyViewToWorld(viewPos)), 2.0 / (gbufferProjection[1][1] * viewHeight));
    }
#endif
    outColor = vec4(finiteColor(color), 1.0);
}
