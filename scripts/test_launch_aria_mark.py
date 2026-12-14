#!/usr/bin/env python3
"""Lockstep tests for the launch-screen ARIA mark. No pillow needed.

The pixels themselves are compared by `render_launch_aria_mark.py --check`
in the "ARIA mark assets" job, which installs pillow and numpy.
"""

from __future__ import annotations

import importlib.util
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "ForgeSwift" / "ForgeSwift"
STORYBOARD = APP / "LaunchScreen.storyboard"
CONTENT = APP / "ContentView.swift"
PAINTER = APP / "AuroraOrbComponents.swift"
BREATH = APP / "ForgeFire.swift"
GEOMETRY = ROOT / "ForgeSwift" / "ForgeCore" / "Sources" / "ForgeCore" / "DesignSystem" / "AriaNestGeometry.swift"

_spec = importlib.util.spec_from_file_location("render_launch_aria_mark", ROOT / "scripts" / "render_launch_aria_mark.py")
gen = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(gen)


class LaunchAriaMarkTests(unittest.TestCase):
    def test_storyboard_shows_the_nest_export_not_the_ember_square(self):
        sb = STORYBOARD.read_text(encoding="utf-8")
        self.assertIn('image="LaunchAriaMark"', sb)
        self.assertIn('<image name="LaunchAriaMark" width="220" height="220"/>', sb)
        self.assertNotIn('id="forge-launch-mark"', sb)
        self.assertNotIn('id="forge-launch-edge"', sb)
        # The ARIA mark is the live nest, never the retired PNG.
        self.assertNotIn("AriaLogo", sb)
        # The storyboard cannot read the token. Its sRGB field has to be the
        # same #09090B or the first SwiftUI frame steps to a different shade.
        tokens = json.loads((ROOT / "shared" / "design-tokens.json").read_text(encoding="utf-8"))
        background = tokens["color"]["background"]
        self.assertEqual(background, "09090B")
        match = re.search(
            r'<color key="backgroundColor" red="([^"]+)" green="([^"]+)" blue="([^"]+)"',
            sb,
        )
        self.assertIsNotNone(match)
        red, green, blue = (float(match.group(i)) for i in range(1, 4))
        self.assertAlmostEqual(red, int(background[0:2], 16) / 255, places=6)
        self.assertAlmostEqual(green, int(background[2:4], 16) / 255, places=6)
        self.assertAlmostEqual(blue, int(background[4:6], 16) / 255, places=6)

    def test_first_swiftui_commit_shows_the_same_asset(self):
        src = CONTENT.read_text(encoding="utf-8")
        field = src.split("struct LaunchBrandField", 1)[1].split("// MARK: - Splash Screen", 1)[0]
        self.assertIn('static let ariaMarkAsset = "LaunchAriaMark"', field)
        self.assertIn("Image(Self.ariaMarkAsset)", field)
        self.assertIn("static let markSide: CGFloat = 220", field)
        self.assertIn(
            "static let backgroundHex = ForgeDesignTokens.ColorHex.background",
            field,
        )

    def test_shipping_splash_shows_the_same_nest_not_the_ember_strike(self):
        """The storyboard → splash hand-off is the nest, not the ember anvil.

        ForgeStrikeMark is a 60 Hz Canvas. Compiling that Metal pipeline on
        the main thread pinned cold sample 0 at 2.03s (limit 2.0s).
        """
        src = CONTENT.read_text(encoding="utf-8")
        splash = src.split("struct ForgeSplashScreen", 1)[1].split("#Preview(\"Forge splash\")", 1)[0]
        self.assertIn("Image(Self.markAsset)", splash)
        self.assertIn("static let markAsset = LaunchBrandField.ariaMarkAsset", splash)
        self.assertIn("static let backdropHex = LaunchBrandField.backgroundHex", splash)
        self.assertNotIn("ForgeStrikeMark(", splash)
        self.assertNotIn("RoundedRectangle(cornerRadius: 36", splash)
        self.assertNotIn("LaunchBrandField.ember", splash)

    def test_imageset_lists_every_scale_on_disk(self):
        contents = json.loads((gen.IMAGESET / "Contents.json").read_text(encoding="utf-8"))
        files = {image["scale"]: image["filename"] for image in contents["images"]}
        self.assertEqual(files, {f"{s}x": gen.filename(s) for s in gen.SCALES})
        for name in files.values():
            self.assertTrue((gen.IMAGESET / name).is_file(), name)
        self.assertEqual(contents["properties"]["template-rendering-intent"], "original")

    def test_generator_reads_the_live_geometry(self):
        g = gen.geometry()
        self.assertEqual(len(g["radii"]), 3)
        for key in ("eccentricity", "tiltDeg", "phaseOffsets", "ringOpacities"):
            self.assertEqual(len(g[key]), 3, key)
        self.assertEqual(g["markSide"], 220)
        self.assertEqual(g["pearl"], (0xF7, 0xF4, 0xF0))
        self.assertEqual(g["orange"], (0xFF, 0x4D, 0x00))
        self.assertEqual(len(gen.ring_points(g, 0.0, gen.STILL_WAVE_AMP)), g["pathSamples"])

    def test_port_matches_the_swift_painter(self):
        """Each rule the Python port copies, as written in Swift."""
        painter = PAINTER.read_text(encoding="utf-8")
        for expr in (
            "for index in AriaNestGeometry.visibleRingIndices(size: Double(s)).reversed()",
            "let stroke = pearl",
            "with: .color(stroke.opacity(min(1, pose.opacity + 0.06)))",
            "let line = CGFloat(AriaNestGeometry.strokeWidth(size: Double(s), index: index))",
            "width: s * pose.rx",
            "height: s * pose.ry",
            "let x = CGFloat(point.x) * width * 0.5",
            "let y = CGFloat(point.y) * height * 0.5",
            "let rx = x * cosR - y * sinR",
            "let ry = x * sinR + y * cosR",
            "let diameter = size * core.diameter",
            "context.fill(Path(ellipseIn: body), with: .color(orange))",
            "? AriaNestGeometry.stillPose",
        ):
            self.assertIn(expr, painter)

        geometry = GEOMETRY.read_text(encoding="utf-8")
        for expr in (
            "let tilt = tiltDeg[i] * .pi / 180",
            "let phase = phaseOffsets[i] * .pi * 2",
            "let still = stillPoseAngleDeg * .pi / 180 + phase",
            "orbit = still\n            wavePhase = phase\n            waveAmp = 0.012",
            "rx: radius * (1 + ecc)",
            "ry: radius * (1 - ecc)",
            "rotation: tilt + orbit",
            "guard !reduceMotion else { return pose }",
            "sx: 1, sy: 1, glow: 0.48",
            "diameter: orbDiameterIdle",
            "let raw = size < heroMinimumSize ? strokeWidthCompact : strokeWidthHero",
            "let soft = min(0.42, max(0.12, roundness))",
            "let amp = min(0.05, max(0, waveAmp))",
            "let hexBias = 1.0 + (1.0 - soft) * hexBiasAmount * cos(6 * angle)",
            "0.72 * sin(2 * angle + wavePhase)",
            "+ 0.28 * sin(6 * angle - wavePhase * 0.45)",
        ):
            self.assertIn(expr, geometry)

        # Frozen nests do not breathe, so the still pose is drawn at scale 1.
        self.assertIn("guard !reduceMotion, hero else { return 1 }", BREATH.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
