"""Page clips of the CurseForge description from Shots frames (<name>_0000.png ...), 1280x720 in-game captures.

Usage: python gifs.py <frames dir> <out dir>
Each clip: frames (one or more runs of a name, with first/last index), playback fps, loop cross-fade frames and
a still frame held at the end. Real-time clips were captured at 20 fps, time-lapses at one frame per 20 game ticks.
Whole screen, 720 px, own palette per clip, gifsicle lossy.
"""
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

import imageio_ffmpeg
from PIL import Image

GIFSICLE = os.environ.get("GIFSICLE", "gifsicle")
WIDTH = 640
OUT_FPS = 15  # real-time clips are resampled from 20 fps

# name: ([(frame prefix, first, last)], fps, loop cross-fade, hold frames at the end, lossy)
CLIPS = {
    "sunset": ([("gset", 20, 109)], 20, 0, 30, 80),
    "sunrise": ([("grise", 0, 109)], 20, 0, 30, 80),
    "water": ([("gwater", 0, 89)], 20, 12, 0, 80),
    "underwater": ([("gunder", 0, 89)], 20, 12, 0, 80),
    "foliage": ([("gcherry", 0, 89)], 20, 12, 0, 90),
    "storm": ([("gstorm", 20, 49), ("gstorm2", 0, 49)], 20, 0, 0, 90),
}


def frames(src, runs):
    out = []
    for prefix, first, last in runs:
        out += [src / f"{prefix}_{i:04d}.png" for i in range(first, last + 1)]
    return [Image.open(f).convert("RGB") for f in out]


def build(src, out_dir, name, spec):
    runs, fps, fade, hold, lossy = spec
    imgs = frames(src, runs)
    if fade:  # the clip's end blends into the frames before its start: a seamless loop
        body = imgs[fade:]
        for j in range(fade):
            k = len(body) - fade + j
            body[k] = Image.blend(body[k], imgs[j], (j + 1) / (fade + 1))
        imgs = body
    imgs += [imgs[-1]] * hold
    tmp = tempfile.mkdtemp()
    h = round(imgs[0].height * WIDTH / imgs[0].width)
    for k, im in enumerate(imgs):
        im.resize((WIDTH, h), Image.LANCZOS).save(os.path.join(tmp, "%04d.png" % k))
    gif = str(out_dir / f"{name}.gif")
    subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-y", "-loglevel", "error", "-framerate", str(fps), "-i",
                    os.path.join(tmp, "%04d.png"), "-vf",
                    f"fps={OUT_FPS},split[a][b];[a]palettegen=stats_mode=full[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle",
                    "-loop", "0", gif], check=True)
    shutil.rmtree(tmp)
    subprocess.run([GIFSICLE, "-O3", f"--lossy={lossy}", "--batch", gif], check=True)
    print(name, len(imgs), "frames", round(os.path.getsize(gif) / 1e6, 2), "MB")


if __name__ == "__main__":
    src, out_dir = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
    only = sys.argv[3:]
    for name, spec in CLIPS.items():
        if not only or name in only:
            build(src, out_dir, name, spec)
