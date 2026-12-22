#!/usr/bin/env python3
"""Generate every launcher icon from fadm-loop-logo-v2.png (the v1.5 FA/DM/L-cassette-P lockup).

Android  app/android/app/src/main/res/
         mipmap-*/ic_launcher.png, ic_launcher_round.png  (API 24-25 legacy)
         drawable-*/ic_launcher_art.png, ic_launcher_mono.png (adaptive layers, API 26+)
         drawable/ic_launcher_foreground.xml, ic_launcher_monochrome.xml (inset)
         mipmap-anydpi-v26/ic_launcher.xml, ic_launcher_round.xml, values/ic_launcher_background.xml
Linux    linux-packaging/icon-{16..512}.png, app/linux/runner/fadm-icon.png (window icon fallback)
Adaptive icon: black background layer; the artwork is scaled so that its whole
bounding square (corners included) sits inside the 72 dp circular mask.
"""
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "icon-src/fadm-loop-logo-v2.png"
RES = ROOT / "app/android/app/src/main/res"
LIN = ROOT / "linux-packaging"

im = Image.open(SRC).convert("RGBA")
_bg = Image.new("RGBA", im.size, (0, 0, 0, 255))   # the logo is on pure black
_bg.alpha_composite(im)
im = _bg.convert("RGB")
g = np.array(im.convert("L"))
ys, xs = np.nonzero(g > 24)
x0, x1, y0, y1 = xs.min(), xs.max(), ys.min(), ys.max()
cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
side_c = max(x1 - x0, y1 - y0) + 1
print("content bbox", (x0, y0, x1, y1), "side", side_c)
SIDE = min(im.width, im.height, int(side_c * 1.06))   # square crop centred on the content (≈3% margin)
bx = int(round(min(max(cx - SIDE / 2, 0), im.width - SIDE)))
by = int(round(min(max(cy - SIDE / 2, 0), im.height - SIDE)))
sq = im.crop((bx, by, bx + SIDE, by + SIDE))
ratio = side_c / SIDE                          # content side / crop side


def rounded(img, radius_frac):
    s = img.size[0]
    m = Image.new("L", (s * 4, s * 4), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, s * 4 - 1, s * 4 - 1), radius=radius_frac * s * 4, fill=255)
    m = m.resize((s, s), Image.LANCZOS)
    out = img.convert("RGBA")
    out.putalpha(m)
    return out


def circle(img, content_frac):
    """Legacy round icon: black disc, artwork scaled to fit inside it."""
    s = img.size[0]
    disc = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    m = Image.new("L", (s * 4, s * 4), 0)
    ImageDraw.Draw(m).ellipse((0, 0, s * 4 - 1, s * 4 - 1), fill=255)
    disc.paste(Image.new("RGBA", (s, s), (0, 0, 0, 255)), (0, 0), m.resize((s, s), Image.LANCZOS))
    a = int(round(s * content_frac))
    art = img.resize((a, a), Image.LANCZOS).convert("RGBA")
    disc.alpha_composite(art, ((s - a) // 2, (s - a) // 2))
    return disc


# ---- Android legacy mipmaps (48dp) ------------------------------------------
dens = {"mdpi": 1.0, "hdpi": 1.5, "xhdpi": 2.0, "xxhdpi": 3.0, "xxxhdpi": 4.0}
for d, f in dens.items():
    px = int(round(48 * f))
    big = sq.resize((px * 4, px * 4), Image.LANCZOS)
    sqi = rounded(big, 0.075).resize((px, px), Image.LANCZOS)
    (RES / f"mipmap-{d}").mkdir(parents=True, exist_ok=True)
    sqi.save(RES / f"mipmap-{d}/ic_launcher.png", optimize=True)
    # round: content corners must sit inside the disc -> side*ratio*0.707 <= 0.5
    rd = circle(sq.resize((px * 4, px * 4), Image.LANCZOS), 0.70)
    rd = rd.resize((px, px), Image.LANCZOS)
    rd.save(RES / f"mipmap-{d}/ic_launcher_round.png", optimize=True)

# ---- Android adaptive layers --------------------------------------------------
# 108 dp canvas, 72 dp visible circle (r = 36 dp). Content square side = 50 dp
# -> its corners are at 35.4 dp from the centre: nothing is cropped by a circle mask.
CONTENT_DP = 50.0
ART_DP = CONTENT_DP / ratio                    # whole crop square in dp (~53.8)
inset_pct = (108 - ART_DP) / 2 / 108 * 100
lum_src = np.array(sq.convert("L")).astype(np.float32)
for d, f in dens.items():
    px = int(round(ART_DP * f))
    art = sq.resize((px, px), Image.LANCZOS)
    out = RES / f"drawable-{d}"
    out.mkdir(parents=True, exist_ok=True)
    art.save(out / "ic_launcher_art.png", optimize=True)
    lum = np.array(art.convert("L")).astype(np.float32)
    a = np.clip((lum - 28) / 140, 0, 1)
    mono = np.dstack([np.full(lum.shape, 255, np.uint8)] * 3 + [(a * 255).astype(np.uint8)])
    Image.fromarray(mono, "RGBA").save(out / "ic_launcher_mono.png", optimize=True)

(RES / "drawable").mkdir(exist_ok=True)
for name, bmp in (("ic_launcher_foreground", "ic_launcher_art"), ("ic_launcher_monochrome", "ic_launcher_mono")):
    (RES / f"drawable/{name}.xml").write_text(f'''<?xml version="1.0" encoding="utf-8"?>
<inset xmlns:android="http://schemas.android.com/apk/res/android"
    android:drawable="@drawable/{bmp}"
    android:insetLeft="{inset_pct:.2f}%"
    android:insetTop="{inset_pct:.2f}%"
    android:insetRight="{inset_pct:.2f}%"
    android:insetBottom="{inset_pct:.2f}%" />
''')
(RES / "mipmap-anydpi-v26").mkdir(exist_ok=True)
adaptive = '''<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@drawable/ic_launcher_foreground" />
    <monochrome android:drawable="@drawable/ic_launcher_monochrome" />
</adaptive-icon>
'''
for n in ("ic_launcher", "ic_launcher_round"):
    (RES / f"mipmap-anydpi-v26/{n}.xml").write_text(adaptive)
(RES / "values/ic_launcher_background.xml").write_text('''<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">#000000</color>
</resources>
''')

# ---- Linux -------------------------------------------------------------------
for s in (16, 24, 32, 48, 64, 128, 256, 512):
    big = sq.resize((s * 4, s * 4), Image.LANCZOS)
    rounded(big, 0.075).resize((s, s), Image.LANCZOS).save(LIN / f"icon-{s}.png", optimize=True)
rounded(sq.resize((1024, 1024), Image.LANCZOS), 0.075).resize((256, 256), Image.LANCZOS).save(
    ROOT / "app/linux/runner/fadm-icon.png", optimize=True)
# 1024 master (store/readme use)
sq.resize((1024, 1024), Image.LANCZOS).save(ROOT / "icon-src/fadm-loop-icon-1024.png", optimize=True)
print("art dp", ART_DP, "inset %", inset_pct)
