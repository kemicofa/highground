"""Shared controls are usable through every shipped addon's manifests."""
import struct
import subprocess
import unittest
from pathlib import Path
import runpy

from support import addons, build


class UIComponentTests(unittest.TestCase):
    def test_bounty_controls_are_reproducible_and_packaged(self):
        root = Path(__file__).resolve().parents[1]
        generator = runpy.run_path(str(root / "tools/bounty_icons.py"))
        sources = build.package_sources(addons.load()["Highground"])
        for name, function in (("BountyIcons", "build"), ("BountyUnknown", "portrait")):
            data = generator[function]()
            self.assertEqual((root / f"libs/HighgroundKit/media/{name}.tga").read_bytes(), data)
            self.assertEqual(sources[f"Highground/libs/media/{name}.tga"].read_bytes(), data)

    def test_wanted_poster_assets_keep_their_alpha_and_orientation(self):
        sources = build.package_sources(addons.load()["Highground"])
        media = "Highground/libs/media/"
        for name, height in (("BountyPaper", 1024), ("BountySeal", 512)):
            data = sources[media + name + ".tga"].read_bytes()
            # Uncompressed 32-bit BGRA with eight alpha bits.
            self.assertEqual(data[:3], bytes((0, 0, 2)))
            width, rows, bits, flags = struct.unpack_from("<HHBB", data, 12)
            self.assertEqual((width, rows, bits, flags & 15), (1024, height, 32, 8))
            self.assertEqual(len(data), 18 + height * width * 4)

            def pixel(x, y):
                row = y if flags & 32 else height - 1 - y
                return struct.unpack_from("4B", data, 18 + 4 * (width * row + x))

            self.assertLess(pixel(0, 0)[3], 8)
            if name == "BountyPaper":
                self.assertGreater(pixel(512, 512)[3], 240)  # opaque writing area
                self.assertLess(pixel(512, 36)[2], 130)  # nail at the top
            else:
                self.assertLess(pixel(512, 256)[3], 8)  # opening for the game portrait
                blue, green, red, alpha = pixel(644, 424)
                self.assertGreater(alpha, 240)
                self.assertGreater(red, 2 * max(blue, green))  # wax below the portrait
        self.assertIn(media + "Rye-Regular.ttf", sources)
        self.assertIn("SIL OPEN FONT LICENSE", sources[media + "OFL-rye.txt"].read_text())

    def test_progress_circle_is_reproducible_and_packaged(self):
        root = Path(__file__).resolve().parents[1]
        generate = runpy.run_path(str(root / "tools/progress_circle.py"))["build"]
        data = generate()
        self.assertEqual((root / "libs/HighgroundKit/media/ProgressCircle.tga").read_bytes(), data)
        for name, addon in addons.load(include_deprecated=True).items():
            with self.subTest(addon=name):
                sources = build.package_sources(addon)
                self.assertEqual(sources[f"{name}/libs/media/ProgressCircle.tga"].read_bytes(), data)

    def test_map_ring_is_reproducible_and_packaged(self):
        root = Path(__file__).resolve().parents[1]
        data = runpy.run_path(str(root / "tools/map_ring.py"))["build"]()
        self.assertEqual((root / "libs/HighgroundKit/media/MapRing.tga").read_bytes(), data)
        for name, addon in addons.load(include_deprecated=True).items():
            with self.subTest(addon=name):
                sources = build.package_sources(addon)
                self.assertEqual(sources[f"{name}/libs/media/MapRing.tga"].read_bytes(), data)

    def test_shared_corner_art_is_reproducible_and_packaged(self):
        root = Path(__file__).resolve().parents[1]
        generate = runpy.run_path(str(root / "tools/control_corners.py"))["build"]
        relative = "libs/media/ControlCorners.tga"
        data = generate()
        self.assertEqual((root / "libs/HighgroundKit/media/ControlCorners.tga").read_bytes(), data)
        for name, addon in addons.load(include_deprecated=True).items():
            with self.subTest(addon=name):
                sources = build.package_sources(addon)
                self.assertEqual(sources[f"{name}/{relative}"].read_bytes(), data)

    def test_components_across_addons_and_clients(self):
        for name, addon in addons.load(include_deprecated=True).items():
            for client, build in (("cata", 40402), ("retail", 120100), ("retail", 16001)):
                with self.subTest(addon=name, client=client, build=build):
                    result = subprocess.run(
                        ["luajit", "../../tests/ui_components.lua", name, client, str(build)],
                        cwd=addon.path, text=True, capture_output=True,
                    )
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
