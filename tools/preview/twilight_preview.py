"""Twilight sky panoramas at the exposure composite1 applies: the sun's azimuth in the centre, the side opposite the
sun at both edges, elevation -6..70 degrees (squared spacing), a grass-coloured band below the horizon lit by the
same sun and sky. Rows: sun at -10, -6, -3, -1, 1.5, 4, 8 and 15 degrees. Also prints sRGB at fixed points
(azimuth from the sun / elevation, degrees) for tuning by numbers.

Usage: python tools/preview/twilight_preview.py <out.png> [dawn] [warm=0..1] [cold=0..1]
  dawn   worldTime of a sunrise (morning() = 1) instead of a sunset
  warm   biomeTropical (warm and coastal land), cold = biomeCold; both 0 by default (temperate land)
"""
import math
import sys

import moderngl
import numpy as np
from PIL import Image

from glsl import expand

W, H = 900, 150
ROWS = (-10, -6, -3, -1, 1.5, 4, 8, 15)
POINTS = [(0, 1), (0, 4), (0, 10), (0, 25), (0, 50), (180, 1), (180, 5), (180, 10), (180, 18), (180, 35), (90, 3),
          (90, 30)]

LIGHT = '''
#include "/lib/common.glsl"
#include "/lib/atmosphere.glsl"
uniform vec3 previewSun;
out vec4 fragColor;
vec3 ambientIrradiance(vec3 sunDir) {
    vec3 sum = vec3(0.0); float weight = 0.0;
    for (int r = 0; r < 3; r++) {
        float y = (float(r) + 0.5) / 3.0; float horizontal = sqrt(1.0 - y * y);
        for (int s = 0; s < 6; s++) {
            float a = (float(s) + 0.5 * float(r)) / 6.0 * 2.0 * PI;
            vec3 dir = vec3(cos(a) * horizontal, y, sin(a) * horizontal);
            sum += skyRadiance(dir, sunDir, 6) * y; weight += y;
        }
    }
    return sum / weight * PI * 1.4;
}
void main() {
    int x = int(gl_FragCoord.x);
    vec3 v;
    if (x == 0) v = SUN_ILLUMINANCE * sunTint(directTransmittance(previewSun.y), previewSun.y) * aboveHorizon(previewSun.y)
            + MOON_ILLUMINANCE * MOON_TINT * directTransmittance(-previewSun.y) * aboveHorizon(-previewSun.y);
    else { v = ambientIrradiance(previewSun); v = mix(vec3(luminance(v)), v, 0.5); }
    fragColor = vec4(v, 1.0);
}
'''
SKY = '''
#include "/lib/common.glsl"
#include "/lib/atmosphere.glsl"
#include "/lib/tonemap.glsl"
uniform vec3 previewSun;
uniform float previewExposure;
uniform vec3 previewDirect;
uniform vec3 previewAmbient;
in vec2 uv;
out vec4 fragColor;
void main() {
    float az = (uv.x - 0.5) * 2.0 * PI;
    float el = radians(-6.0 + 76.0 * uv.y * uv.y);
    vec3 dir = vec3(sin(az) * cos(el), sin(el), cos(az) * cos(el));
    vec3 sky = skyRadiance(dir, previewSun, SKY_STEPS);
    if (dot(dir, previewSun) > 0.9997) sky += vec3(40.0) * directTransmittance(previewSun.y);
    if (el < 0.0) {
        vec3 light = previewAmbient / PI * 0.86 + previewDirect / PI * max(previewSun.y, 0.0) * 0.9;
        sky = vec3(0.19, 0.42, 0.08) * light / (1.0 + luminance(light) * 0.75);
    }
    fragColor = vec4(tonemap(sky * previewExposure), 1.0);
}
'''
VERT = 'in vec2 pos; out vec2 uv; void main() { uv = pos * 0.5 + 0.5; gl_Position = vec4(pos, 0.0, 1.0); }'


def lum(c):
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]


def smoothstep(a, b, x):
    t = min(max((x - a) / (b - a), 0.0), 1.0)
    return t * t * (3 - 2 * t)


def main():
    out = sys.argv[1]
    args = sys.argv[2:]
    dawn = "dawn" in args
    values = dict(a.split("=") for a in args if "=" in a)
    uniforms = {'viewWidth': W, 'viewHeight': H, 'worldTime': 23300 if dawn else 12700,
                'biomeTropical': float(values.get('warm', 0)), 'biomeCold': float(values.get('cold', 0))}
    ctx = moderngl.create_standalone_context()
    head = '#version 330 compatibility\n'
    light = ctx.program(vertex_shader=head + VERT, fragment_shader=head + expand(LIGHT))
    sky = ctx.program(vertex_shader=head + VERT, fragment_shader=head + expand(SKY))
    for prog in (light, sky):
        for name, value in uniforms.items():
            if name in prog:
                prog[name].value = value
    quad = ctx.buffer(np.array([-1, -1, 1, -1, -1, 1, 1, 1], dtype='f4').tobytes())
    light_vao = ctx.vertex_array(light, [(quad, '2f', 'pos')])
    sky_vao = ctx.vertex_array(sky, [(quad, '2f', 'pos')])
    light_tex = ctx.texture((2, 1), 4, dtype='f4')
    light_fbo = ctx.framebuffer([light_tex])
    fbo = ctx.simple_framebuffer((W, H))
    sheet = Image.new('RGB', (W, (H + 4) * len(ROWS)), (40, 40, 40))
    print('sun deg  exposure | ' + ' | '.join(f'{a}/{e}' for a, e in POINTS))
    for i, deg in enumerate(ROWS):
        e = math.radians(deg)
        sun = (0.0, math.sin(e), math.cos(e))
        light['previewSun'].value = sun
        light_fbo.use()
        light_vao.render(moderngl.TRIANGLE_STRIP)
        d = np.frombuffer(light_tex.read(), dtype='f4').reshape(2, 4)
        # Same as sceneExposure() out in the open (EXPOSURE 1, no weather, no biome).
        key = (lum(d[0]) * 0.6 + lum(d[1])) / math.pi
        twilight = smoothstep(-0.2, -0.03, sun[1]) * (1 - smoothstep(0.02, 0.16, sun[1]))
        exposure = min(max(math.sqrt(1.75 * (1 - 0.45 * twilight) / max(key, 1e-3)), 0.9), 2.4)
        sky['previewSun'].value = sun
        sky['previewExposure'].value = exposure
        sky['previewDirect'].value = tuple(d[0][:3])
        sky['previewAmbient'].value = tuple(d[1][:3])
        fbo.use()
        fbo.clear()
        sky_vao.render(moderngl.TRIANGLE_STRIP)
        img = Image.frombytes('RGB', (W, H), fbo.read(components=3)).transpose(Image.FLIP_TOP_BOTTOM)
        sheet.paste(img, (0, i * (H + 4)))
        probes = []
        for a, el in POINTS:
            x = int((a / 360.0 + 0.5) * (W - 1)) if a < 180 else W - 2
            y = H - 1 - int(((el + 6.0) / 76.0) ** 0.5 * (H - 1))
            probes.append('%3d,%3d,%3d' % img.getpixel((x, y)))
        print(f'{deg:7} {exposure:8.2f} | ' + ' | '.join(probes))
    sheet.save(out)
    print('saved', out)


if __name__ == '__main__':
    main()
