# /// script
# dependencies = ["numpy", "scipy", "pillow"]
# ///
"""Renders the home screen's clouds (WakeOn/Assets.xcassets/MemoryClouds).

    uv run scripts/make-memory-clouds.py [--sheet out.png]

Each cloud is a small lit volume: puffs eroded by noise, ray-marched from the front with the sun
up and to the left (the orb's highlight), then coloured from the render portfolio's Hanafubuki
Anime palettes: warm where the sun reaches, cool violet where it doesn't. Every image has a light
(afternoon) and a dark (moonlit) version. `MemoryCloud<n>` holds a memory, `MemoryWisp<n>` drifts
in front of its picture, `MemoryBank<n>` lies along the horizon.
"""
import json, pathlib, sys
import numpy as np
from PIL import Image
from scipy import ndimage as ni

ROOT = pathlib.Path(__file__).resolve().parent.parent / "WakeOn/Assets.xcassets/MemoryClouds"
# shade -> body -> lit -> rim
LIGHT = ["#8f9ac8", "#c9c6dc", "#fbeedd", "#fffaf0"]
DARK = ["#141d42", "#2f3d72", "#66769f", "#cdd8ff"]
SUN = np.array([-0.55, 0.72, 0.42]); SUN /= np.linalg.norm(SUN)


def rgb(h): return np.array([int(h[i:i + 2], 16) for i in (1, 3, 5)], float)


def noise(shape, rng, base, octaves=5):
    out = np.zeros(shape); amp = 1.0
    for o in range(octaves):
        cell = base / 2 ** o
        if cell < 2: break
        grid = [int(np.ceil(s / cell)) + 4 for s in shape]
        small = rng.standard_normal(grid)
        coords = np.meshgrid(*[np.arange(s) / cell + 1.5 for s in shape], indexing="ij", sparse=True)
        out += amp * ni.map_coordinates(small, np.broadcast_arrays(*coords), order=2, mode="nearest")
        amp *= 0.5
    return out / out.std()


def cloud(seed, w, h, d, puffs, flat=0.42, erode=0.26, soft=0.5, sigma=0.085, tall=0.8, feather=1.6):
    """Returns (light 0..1, alpha 0..1), image-oriented, for a volume w x h x d voxels."""
    rng = np.random.default_rng(seed)
    x = np.linspace(-w / h, w / h, w)[:, None, None]
    y = np.linspace(-1, 1, h)[None, :, None]
    z = np.linspace(-d / h, d / h, d)[None, None, :]
    f = np.full((w, h, d), -1.0)
    half = w / h * 0.62
    for _ in range(puffs):
        t = np.clip(rng.normal(0, 0.42), -1, 1)
        env = (1 - t * t) ** 0.8
        r = (0.16 + 0.3 * rng.random()) * (0.4 + 0.6 * env) * tall
        px, pz = t * half, rng.normal(0, 0.2) * env
        py = -flat + env * rng.uniform(0.0, 0.62) * tall
        q = np.sqrt(((x - px) / 1.22) ** 2 + (y - py) ** 2 + (z - pz) ** 2)
        f = np.maximum(f, (1 - q / r) * min(1, r / 0.22))
    f = f + erode * noise(f.shape, rng, h / 4.5)
    dens = np.clip(f / soft, 0, 1)
    dens *= 1 / (1 + np.exp(-(y + flat + 0.06) / 0.05))            # the base melts away
    dens *= np.clip((1 - np.abs(x) * h / w) / 0.12, 0, 1) * np.clip((1 - np.abs(y)) / 0.12, 0, 1)
    dens = ni.gaussian_filter(dens, feather)
    labels, n = ni.label(dens.max(2) > 0.04)                       # one cloud, no stray specks
    if n > 1:
        keep = 1 + np.argmax(ni.sum_labels(np.ones_like(labels), labels, range(1, n + 1)))
        dens *= (labels == keep)[:, :, None]
    tau, step = np.zeros_like(dens), 3.0
    for i in range(1, 26):
        tau += ni.shift(dens, -SUN * step * i, order=1, prefilter=False) * step
    k = sigma * 0.7
    light = 0.62 * np.exp(-k * tau) + 0.38 * np.exp(-k * 0.16 * tau)
    light = light * (0.78 + 0.22 * (y + 1) / 2)
    front = dens[:, :, ::-1] * sigma
    T = np.exp(-np.cumsum(front, 2)); Tprev = np.concatenate([np.ones((w, h, 1)), T[:, :, :-1]], 2)
    wgt = Tprev - T
    alpha = wgt.sum(2)
    lum = (wgt * light[:, :, ::-1]).sum(2) / np.maximum(alpha, 1e-4)
    return lum.T[::-1], alpha.T[::-1]


def colour(lum, alpha, palette):
    solid = alpha > 0.5
    lo, hi = np.percentile(lum[solid], [3, 98])
    v = np.clip((lum - lo) / (hi - lo), 0, 1)
    stops = np.array([rgb(c) for c in palette])
    out = np.stack([np.interp(v, [0, 0.4, 0.8, 1], stops[:, c]) for c in range(3)], -1)
    return Image.fromarray(np.dstack([out, alpha * 255]).round().astype("uint8"), "RGBA")


def save(name, lum, alpha, width):
    folder = ROOT / f"{name}.imageset"; folder.mkdir(parents=True, exist_ok=True)
    images = []
    for mode, palette in (("light", LIGHT), ("dark", DARK)):
        im = colour(lum, alpha, palette)
        im = im.resize((width, round(width * im.height / im.width)), Image.LANCZOS)
        im.save(folder / f"{name}-{mode}.png", optimize=True)
        images.append({"filename": f"{name}-{mode}.png", "idiom": "universal", "scale": "3x",
                       **({"appearances": [{"appearance": "luminosity", "value": "dark"}]} if mode == "dark" else {})})
    (folder / "Contents.json").write_text(json.dumps({"images": images, "info": {"author": "xcode", "version": 1}}, indent=1) + "\n")


def main():
    ROOT.mkdir(parents=True, exist_ok=True)
    (ROOT / "Contents.json").write_text('{"info":{"author":"xcode","version":1}}\n')
    for i in range(6):
        save(f"MemoryCloud{i}", *cloud(11 + i * 7, 300, 170, 120, 34), width=450)
    for i in range(3):
        save(f"MemoryWisp{i}", *cloud(101 + i * 5, 330, 110, 80, 30, flat=0.35, erode=0.3, soft=0.9, sigma=0.05, tall=0.75, feather=3), width=390)
    for i in range(3):
        save(f"MemoryBank{i}", *cloud(201 + i * 9, 520, 130, 90, 70, erode=0.3, soft=0.6, tall=0.9, feather=2), width=780)
    if "--sheet" in sys.argv:
        out = sys.argv[sys.argv.index("--sheet") + 1]
        names = sorted(p.stem for p in ROOT.glob("*.imageset"))
        sheet = Image.new("RGB", (4 * 440, 2 * 3 * 280))
        for m, (mode, top, bottom) in enumerate([("light", "#86a6d2", "#e6eaee"), ("dark", "#070b24", "#223a6b")]):
            grad = np.linspace(0, 1, 840)[:, None, None] * (rgb(bottom) - rgb(top)) + rgb(top)
            sheet.paste(Image.fromarray(np.broadcast_to(grad, (840, 1760, 3)).astype("uint8")), (0, m * 840))
            for n, name in enumerate(names):
                im = Image.open(ROOT / f"{name}.imageset/{name}-{mode}.png"); im.thumbnail((430, 270))
                sheet.paste(im, (n % 4 * 440 + 5, m * 840 + n // 4 * 280 + 5), im)
        sheet.save(out)


main()
