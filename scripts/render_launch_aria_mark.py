#!/usr/bin/env python3
"""Render the launch-screen export of ARIA's live nest mark.

LaunchScreen.storyboard cannot run code, so it shows a static image of the
mark the app paints procedurally: `AriaNestCanvas.paint`
(ForgeSwift/AuroraOrbComponents.swift) over `AriaNestGeometry`
(ForgeCore/.../DesignSystem/AriaNestGeometry.swift) in its still pose, the
frame Reduce Motion users see. This is not `AriaLogo.png`.

Geometry numbers are parsed from AriaNestGeometry.swift on every run, so a
geometry change only needs a re-run. The paint rules below mirror
AriaNestCanvas line for line; scripts/test_launch_aria_mark.py pins the Swift
expressions they copy, so a painter change fails CI until this is updated.

  python3 scripts/render_launch_aria_mark.py           # write the 1x/2x/3x PNGs
  python3 scripts/render_launch_aria_mark.py --check   # exit 1 if they are stale

Needs pillow and numpy (the "ARIA mark assets" CI job installs both).
"""

from __future__ import annotations

import argparse
import math
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
GEOMETRY = ROOT / "ForgeSwift" / "ForgeCore" / "Sources" / "ForgeCore" / "DesignSystem" / "AriaNestGeometry.swift"
CONTENT = ROOT / "ForgeSwift" / "ForgeSwift" / "ContentView.swift"
IMAGESET = ROOT / "ForgeSwift" / "ForgeSwift" / "Assets.xcassets" / "LaunchAriaMark.imageset"
ASSET_NAME = "LaunchAriaMark"
SCALES = (1, 2, 3)
# Coverage is rasterised at SUPERSAMPLE x and box-filtered down, which is
# area-coverage antialiasing like CoreGraphics.
SUPERSAMPLE = 8

# Copied from the Swift painter. scripts/test_launch_aria_mark.py asserts each
# of these expressions is still present in the Swift source.
STILL_WAVE_AMP = 0.012          # AriaNestGeometry.hex(...): reduceMotion waveAmp
STROKE_OPACITY_LIFT = 0.06      # AriaNestCanvas: pose.opacity + 0.06
SOFT_MIN, SOFT_MAX = 0.12, 0.42  # nestRingPoints: roundness clamp
AMP_MAX = 0.05                  # nestRingPoints: waveAmp clamp


def _swift_number(src: str, name: str) -> float:
    m = re.search(rf"static let {name}(?:: (?:Double|Int|CGFloat))? = (-?[\d.]+)\b", src)
    if not m:
        raise SystemExit(f"render_launch_aria_mark: could not read {name} from Swift")
    return float(m.group(1))


def _swift_array(src: str, name: str) -> list[float]:
    m = re.search(rf"static let {name}: \[Double\] = \[([^\]]*)\]", src)
    if not m:
        raise SystemExit(f"render_launch_aria_mark: could not read {name} from Swift")
    return [float(v) for v in m.group(1).split(",")]


def _swift_hex(src: str, name: str) -> tuple[int, int, int]:
    m = re.search(rf'static let {name} = "([0-9A-Fa-f]{{6}})"', src)
    if not m:
        raise SystemExit(f"render_launch_aria_mark: could not read {name} from Swift")
    h = m.group(1)
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


def geometry() -> dict:
    src = GEOMETRY.read_text(encoding="utf-8")
    content = CONTENT.read_text(encoding="utf-8")
    return {
        "radii": _swift_array(src, "radii"),
        "eccentricity": _swift_array(src, "eccentricity"),
        "tiltDeg": _swift_array(src, "tiltDeg"),
        "phaseOffsets": _swift_array(src, "phaseOffsets"),
        "ringOpacities": _swift_array(src, "ringOpacities"),
        "stillPoseAngleDeg": _swift_number(src, "stillPoseAngleDeg"),
        "cornerRoundness": _swift_number(src, "cornerRoundness"),
        "hexBiasAmount": _swift_number(src, "hexBiasAmount"),
        "pathSamples": int(_swift_number(src, "pathSamples")),
        "orbDiameterIdle": _swift_number(src, "orbDiameterIdle"),
        "strokeWidthCompact": _swift_number(src, "strokeWidthCompact"),
        "strokeWidthHero": _swift_number(src, "strokeWidthHero"),
        "heroMinimumSize": _swift_number(src, "heroMinimumSize"),
        "pearl": _swift_hex(src, "pearlHex"),
        "orange": _swift_hex(src, "forgeOrangeHex"),
        # LaunchBrandField.markSide: the 220 pt field the launch screen and
        # the first SwiftUI commit share.
        "markSide": _swift_number(content, "markSide"),
    }


def still_rings(g: dict) -> list[dict]:
    """`AriaNestGeometry.hex(index:time:presence:reduceMotion: true)` for each
    visible ring, outer first (AriaNestCanvas paints `.reversed()`)."""
    rings = []
    for i in reversed(range(len(g["radii"]))):
        radius, ecc = g["radii"][i], g["eccentricity"][i]
        tilt = math.radians(g["tiltDeg"][i])
        phase = g["phaseOffsets"][i] * math.pi * 2
        still = math.radians(g["stillPoseAngleDeg"]) + phase
        rings.append({
            "rx": radius * (1 + ecc),
            "ry": radius * (1 - ecc),
            "rotation": tilt + still,
            "opacity": g["ringOpacities"][i],
            "wavePhase": phase,
            "waveAmp": STILL_WAVE_AMP,
        })
    return rings


def ring_points(g: dict, wave_phase: float, wave_amp: float) -> list[tuple[float, float]]:
    """`AriaNestGeometry.nestRingPoints` on the unit circle."""
    soft = min(SOFT_MAX, max(SOFT_MIN, g["cornerRoundness"]))
    amp = min(AMP_MAX, max(0.0, wave_amp))
    n = g["pathSamples"]
    points = []
    for i in range(n):
        angle = i / n * math.pi * 2
        hex_bias = 1.0 + (1.0 - soft) * g["hexBiasAmount"] * math.cos(6 * angle)
        weave = 0.72 * math.sin(2 * angle + wave_phase) + 0.28 * math.sin(6 * angle - wave_phase * 0.45)
        r = hex_bias * (1.0 + amp * weave)
        points.append((r * math.cos(angle), r * math.sin(angle)))
    return points


def render(scale: int, g: dict | None = None):
    """One PNG at `scale` (points -> pixels), transparent outside the ink."""
    from PIL import Image, ImageDraw

    g = g or geometry()
    side = g["markSide"]
    px = round(side * scale)
    ss = px * SUPERSAMPLE
    k = scale * SUPERSAMPLE  # supersampled pixels per point
    # Pillow addresses pixel centres; shift continuous coordinates by half a pixel.
    c = ss / 2 - 0.5
    stroke = g["strokeWidthHero"] if side >= g["heroMinimumSize"] else g["strokeWidthCompact"]
    stroke = max(g["strokeWidthCompact"], stroke)

    out = Image.new("RGBA", (px, px), (0, 0, 0, 0))

    def composite(mask_big, rgb, opacity):
        nonlocal out
        mask = mask_big.resize((px, px), Image.BOX)
        if opacity < 1:
            mask = mask.point(lambda v: round(v * opacity))
        layer = Image.new("RGBA", (px, px), rgb + (0,))
        layer.putalpha(mask)
        out = Image.alpha_composite(out, layer)

    for ring in still_rings(g):
        w, h = side * ring["rx"], side * ring["ry"]
        cos_r, sin_r = math.cos(ring["rotation"]), math.sin(ring["rotation"])
        pts = []
        for x, y in ring_points(g, ring["wavePhase"], ring["waveAmp"]):
            x, y = x * w * 0.5, y * h * 0.5
            pts.append((c + (x * cos_r - y * sin_r) * k, c + (x * sin_r + y * cos_r) * k))
        mask = Image.new("L", (ss, ss), 0)
        ImageDraw.Draw(mask).line(pts + [pts[0], pts[1]], fill=255, width=round(stroke * k), joint="curve")
        composite(mask, g["pearl"], min(1.0, ring["opacity"] + STROKE_OPACITY_LIFT))

    # Metal sun in the still pose: flat Forge orange, sx = sy = 1, no glow.
    r = side * g["orbDiameterIdle"] / 2 * k
    mask = Image.new("L", (ss, ss), 0)
    ImageDraw.Draw(mask).ellipse([c - r, c - r, c + r, c + r], fill=255)
    composite(mask, g["orange"], 1.0)
    return out


def filename(scale: int) -> str:
    return f"{ASSET_NAME}.png" if scale == 1 else f"{ASSET_NAME}@{scale}x.png"


def write() -> None:
    g = geometry()
    IMAGESET.mkdir(parents=True, exist_ok=True)
    for scale in SCALES:
        render(scale, g).save(IMAGESET / filename(scale), optimize=True)
    print(f"render_launch_aria_mark: wrote {', '.join(filename(s) for s in SCALES)}")


def check() -> int:
    import numpy as np
    from PIL import Image

    g = geometry()
    stale = []
    for scale in SCALES:
        path = IMAGESET / filename(scale)
        if not path.exists():
            stale.append(f"missing {path.relative_to(ROOT)}")
            continue
        committed = np.asarray(Image.open(path).convert("RGBA"), dtype=np.int16)
        fresh = np.asarray(render(scale, g), dtype=np.int16)
        if committed.shape != fresh.shape:
            stale.append(f"{path.name}: size {committed.shape[:2]} != {fresh.shape[:2]}")
            continue
        # Compare premultiplied so invisible colour under alpha 0 cannot fail it.
        a = committed[..., :3] * committed[..., 3:] // 255
        b = fresh[..., :3] * fresh[..., 3:] // 255
        diff = np.abs(np.concatenate([a - b, committed[..., 3:] - fresh[..., 3:]], axis=-1))
        if diff.max() > 24 or diff.mean() > 0.5:
            stale.append(f"{path.name}: max diff {int(diff.max())}, mean {diff.mean():.3f}")
    if stale:
        print("LaunchAriaMark is stale against AriaNestGeometry / AriaNestCanvas:")
        print("\n".join(f"  {s}" for s in stale))
        print("Re-run: python3 scripts/render_launch_aria_mark.py")
        return 1
    print("render_launch_aria_mark: LaunchAriaMark matches the nest still pose")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--check", action="store_true", help="fail if the committed PNGs are stale")
    args = parser.parse_args()
    if args.check:
        return check()
    write()
    return 0


if __name__ == "__main__":
    sys.exit(main())
