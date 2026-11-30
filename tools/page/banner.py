"""Title banner of the CurseForge page: one screenshot of a pink sunset over a river (Shots, world Shots, time 12795,
-272.5 80 518.5 yaw 70 pitch 2, Ultra preset), out of focus and darkened behind the title on the left, sharp on the
right, as on the Hands-On pages: a still picture, not a GIF. The
name in Fraunces (OFL, fonts/).

Usage: python banner.py <screenshot> <out.jpg> [top 0..1]
Writes a 1600x520 picture; top is where the 520 px band starts in the screenshot scaled to 1600 wide.
"""
import pathlib
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

W, H = 1600, 520
FONTS = pathlib.Path(__file__).parent / "fonts"


def scene_masks():
    x = np.linspace(0, 1, W)[None, :, None]
    y = np.linspace(0, 1, H)[:, None, None]
    focus = np.clip((x - 0.42) / 0.3, 0, 1)
    shade = np.clip(1.0 - 0.75 * np.clip((0.72 - x) / 0.6, 0, 1) ** 1.1, 0.25, 1.0)
    shade = shade * (1.0 - 0.3 * np.clip((y - 0.78) / 0.22, 0, 1))
    return focus, shade


def scene(src, top, masks):
    src = src.resize((W, round(src.height * W / src.width)), Image.LANCZOS)
    y0 = max(0, min(src.height - H, int(src.height * top)))
    crop = src.crop((0, y0, W, y0 + H))
    sharp = np.array(crop, np.float32)
    soft = np.array(crop.filter(ImageFilter.GaussianBlur(7)), np.float32)
    focus, shade = masks
    bg = soft * (1 - focus) + sharp * focus
    tint = np.array([30, 16, 34], np.float32)  # dusk violet, not black
    bg = bg * shade + tint * (1 - shade)
    return Image.fromarray(np.clip(bg, 0, 255).astype(np.uint8), "RGB").convert("RGBA")


def title_layer():
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    font = ImageFont.truetype(str(FONTS / "Fraunces.ttf"), 112)
    font.set_variation_by_axes([144, 700, 100, 1])
    small = ImageFont.truetype(str(FONTS / "Fraunces.ttf"), 30)
    small.set_variation_by_axes([24, 500, 50, 0])
    tx, ty = 70, 140
    title = "Pocky Shaders"
    mask = Image.new("L", (W, H), 0)
    ImageDraw.Draw(mask).text((tx, ty), title, font=font, fill=255)
    glow = Image.new("RGBA", (W, H), (255, 150, 110, 0))
    glow.putalpha(mask.filter(ImageFilter.GaussianBlur(22)).point(lambda a: int(a * 0.45)))
    layer.alpha_composite(glow)
    shadow = Image.new("RGBA", (W, H), (24, 8, 20, 0))
    shadow.putalpha(mask.filter(ImageFilter.GaussianBlur(3)).point(lambda a: int(a * 0.85)))
    layer.alpha_composite(shadow, (4, 6))
    grad = np.zeros((H, W, 4), np.uint8)
    gy = np.clip((np.arange(H)[:, None] - ty - 25) / 140.0, 0, 1)
    top_c, bot_c = np.array([255, 236, 204]), np.array([238, 128, 104])
    grad[..., :3] = (top_c * (1 - gy[..., None]) + bot_c * gy[..., None]).astype(np.uint8)
    grad[..., 3] = np.array(mask)
    layer.alpha_composite(Image.fromarray(grad, "RGBA"))
    d = ImageDraw.Draw(layer)
    line_y = ty + 165
    end = tx + font.getbbox(title)[2]  # the rule runs to the title's last letter
    d.line([(tx + 6, line_y), (end, line_y)], fill=(236, 140, 112, 210), width=2)
    d.text((tx + 6, line_y + 20), "Cosy, natural light for Iris", font=small, fill=(255, 226, 206, 255))
    return layer


if __name__ == "__main__":
    shot, out = pathlib.Path(sys.argv[1]), sys.argv[2]
    top = float(sys.argv[3]) if len(sys.argv) > 3 else 0.2
    img = scene(Image.open(shot).convert("RGB"), top, scene_masks())
    img.alpha_composite(title_layer())
    img.convert("RGB").save(out, quality=92, optimize=True, progressive=True)
    print(out)
