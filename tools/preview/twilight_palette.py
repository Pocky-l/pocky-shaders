"""The sunrise/sunset palette of lib/atmosphere.glsl, designed in display colours.

Each target below is the sRGB colour the screen should show at that point of the sky for that sun height. The tool
inverts the pack's tonemap (lib/tonemap.glsl in clear weather, with the twilight saturation boost) at the exposure the
game applies there and writes the radiance constants TWILIGHT_TROPICAL, TWILIGHT_NATURAL and TWILIGHT_CLOUDS.

Usage: python tools/preview/twilight_palette.py          print the constants
       python tools/preview/twilight_palette.py --write  replace them in shaders/lib/atmosphere.glsl
Check the result on screen with twilight_preview.py.
"""
import pathlib
import re
import sys

import numpy as np

ATMOSPHERE = pathlib.Path(__file__).resolve().parents[2] / 'shaders' / 'lib' / 'atmosphere.glsl'

# Sun heights (degrees, TWILIGHT_SUN in atmosphere.glsl) and the exposure sceneExposure() gives there in clear
# weather (twilight_preview.py prints it).
SUN = [10, 4, 1, -2, -5, -9]
EXPOSURE = [1.25, 1.46, 2.4, 2.4, 2.4, 2.4]
# Per sun height: horizon under the sun, glow over it (~5 deg), mid sky towards it (~20 deg), zenith, mid sky away,
# belt over the Earth's shadow, horizon opposite the sun.
TROPICAL = [
    [(255, 214, 150), (255, 232, 196), (236, 214, 190), (96, 150, 214), (150, 180, 224), (220, 200, 200), (232, 206, 186)],
    [(255, 186, 96), (255, 212, 150), (246, 190, 160), (76, 136, 208), (176, 170, 214), (244, 176, 170), (246, 186, 160)],
    [(255, 150, 60), (255, 190, 110), (232, 140, 150), (70, 112, 194), (186, 138, 196), (250, 150, 162), (240, 152, 148)],
    [(252, 128, 56), (250, 160, 96), (220, 112, 140), (72, 90, 166), (176, 106, 178), (236, 126, 162), (112, 102, 162)],
    [(232, 100, 50), (222, 110, 80), (172, 76, 136), (54, 50, 122), (116, 76, 142), (152, 90, 142), (62, 62, 112)],
    [(150, 56, 46), (120, 56, 72), (90, 50, 106), (28, 32, 72), (50, 46, 90), (56, 46, 86), (36, 40, 76)],
]
NATURAL = [
    [(255, 214, 150), (255, 220, 166), (222, 216, 206), (94, 146, 212), (146, 180, 222), (206, 206, 212), (220, 210, 198)],
    [(255, 194, 110), (255, 216, 160), (232, 200, 176), (82, 136, 206), (160, 176, 212), (220, 188, 182), (228, 198, 178)],
    [(255, 164, 76), (255, 196, 120), (226, 178, 172), (78, 122, 198), (166, 162, 196), (226, 170, 170), (222, 172, 162)],
    [(252, 140, 66), (248, 170, 104), (206, 152, 166), (70, 96, 172), (146, 142, 186), (216, 150, 166), (100, 110, 156)],
    [(220, 96, 56), (196, 106, 92), (140, 110, 152), (46, 66, 132), (96, 96, 146), (120, 106, 146), (56, 66, 112)],
    [(140, 66, 50), (106, 66, 76), (70, 66, 106), (26, 36, 80), (46, 52, 92), (46, 50, 86), (34, 42, 78)],
]
# Clouds per sun height: lit side seen towards the sun, lit side seen away from it, shaded side (tropical; the shader
# desaturates them for natural sunsets).
CLOUDS = [
    [(255, 244, 232), (250, 238, 236), (172, 176, 208)],
    [(255, 230, 196), (250, 214, 206), (156, 152, 192)],
    [(255, 176, 100), (250, 160, 166), (118, 108, 170)],
    [(255, 150, 92), (240, 118, 160), (104, 96, 160)],
    [(222, 90, 90), (182, 80, 142), (70, 60, 112)],
    [(92, 46, 66), (62, 42, 82), (34, 34, 70)],
]
# Brightest channel of a target: the tonemap flattens near white, and inverting 255 gave radiance around 5, which
# flooded the fog, the ambient light and reflections.
CAP = 236
LUMA = np.array([0.2126, 0.7152, 0.0722])


def filmic(x):
    x = np.asarray(x, float)
    return np.clip((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14) + 0.3 * x * np.exp(-6 * x), 0, 1)


def hue_keeping(x):
    l = x @ LUMA
    c = x * (filmic(l) / max(l, 1e-6))
    peak = c.max()
    if peak > 1:
        c = c / peak
        c = c + (1 - c) * c * (0.6 - 0.6 / peak)
    return c


def displayed(x):
    """Linear display colour of scene radiance x (after exposure): grade (warmth 1, twilight saturation) + tonemap."""
    g = np.asarray(x, float) * np.array([1.015, 1.003, 0.98])
    l = g @ LUMA
    g = np.maximum(l + (g - l) * 1.12, 0)
    return np.clip(0.25 * filmic(g) + 0.75 * hue_keeping(g), 0, 1)


def srgb_to_linear(c):
    c = np.asarray(c, float)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def radiance(target, exposure):
    c = np.array(target, float)
    if c.max() > CAP:
        c = c * CAP / c.max()
    goal = srgb_to_linear(c / 255.0)
    x = goal + 1e-4
    for _ in range(400):
        x = x * ((goal + 1e-5) / (displayed(x) + 1e-5)) ** 0.7
    return x / exposure


def declaration(name, rows):
    items = [radiance(c, EXPOSURE[k]) for k, row in enumerate(rows) for c in row]
    lines = [f'const vec3 {name}[{len(items)}] = vec3[](']
    row = '    '
    for i, v in enumerate(items):
        piece = 'vec3(%.5f, %.5f, %.5f)' % tuple(v) + (', ' if i < len(items) - 1 else '')
        if len(row) + len(piece) > 118:
            lines.append(row.rstrip())
            row = '    '
        row += piece
    lines.append(row.rstrip() + ');')
    return name, '\n'.join(lines)


def main():
    decls = [declaration('TWILIGHT_TROPICAL', TROPICAL), declaration('TWILIGHT_NATURAL', NATURAL),
             declaration('TWILIGHT_CLOUDS', CLOUDS)]
    if '--write' not in sys.argv:
        print('\n'.join(d for _, d in decls))
        return
    text = ATMOSPHERE.read_text(encoding='utf-8')
    for name, decl in decls:
        text, count = re.subn(r'const vec3 ' + name + r'\[\d+\] = vec3\[\]\(.*?\);', lambda m: decl, text,
                              flags=re.S)
        if count != 1:
            sys.exit(f'{name} not found once in {ATMOSPHERE}')
    ATMOSPHERE.write_bytes(text.encode('utf-8'))
    print('written', ATMOSPHERE)


if __name__ == '__main__':
    main()
