"""The addon manifest (scripts/addons.py) reads its facts from the TOCs."""
import re
import unittest

from support import ROOT, TempTestCase, addons


class ManifestTests(TempTestCase):
    def test_every_addon_folder_is_listed(self):
        folders = sorted(p.name for p in (ROOT / "addons").iterdir()
                         if p.is_dir() and any(p.glob("*.toc")) and addons.field(p, "X-Internal") != "true")
        self.assertEqual(sorted(self.manifest), folders)

    def test_highground_alone_is_the_latest_release(self):
        self.assertEqual([n for n, a in self.manifest.items() if a.latest], ["Highground"])

    def test_tags_and_names_follow_the_publish_path(self):
        for name, addon in self.manifest.items():
            with self.subTest(addon=name):
                version = addon.version
                self.assertEqual(addon.label(), version + (f"-{addon.release_stage}" if addon.prerelease else ""))
                self.assertEqual(addon.tag(), ("v" if addon.latest else f"{name}-v") + addon.label())
                self.assertEqual(addon.curseforge_tag(), "curseforge-" + addon.tag())
                self.assertEqual(addon.zip_name(), f"{name}-{version}.zip")
                self.assertEqual(addon.artifact(), f"{name}-{version}")
                self.assertEqual(addon.dist("out").as_posix(), f"out/{name}")

    def test_titles_and_projects_come_from_the_tocs(self):
        for name, addon in self.manifest.items():
            with self.subTest(addon=name):
                toc = (addon.path / f"{name}.toc").read_text()
                self.assertIn(f"## Title: {addon.title}\n", toc)
                if addon.project:
                    self.assertIn(f"## X-Curse-Project-ID: {addon.project}\n", toc)
                else:
                    self.assertNotIn("## X-Curse-Project-ID", toc)

    def test_release_type_comes_from_the_tocs(self):
        addon = self.copy_addons()["Highground"]
        tocs = list(addon.path.glob("*.toc"))
        for toc in tocs:
            toc.write_text(re.sub(r"^## X-Release-Type:.*\n", "", toc.read_text(), flags=re.M))
        self.assertEqual((addon.release_type, addon.prerelease), ("release", False))
        for toc in tocs:
            toc.write_text(toc.read_text().replace("## Version:", "## X-Release-Type: Alpha\n## Version:"))
        self.assertEqual((addon.release_type, addon.prerelease), ("alpha", True))
        version = addon.version
        self.assertEqual((addon.tag(), addon.curseforge_tag(), addon.wago_tag()),
                         (f"v{version}-alpha", f"curseforge-v{version}-alpha", f"wago-v{version}-alpha"),
                         "an alpha's tags never claim the release's")
        self.assertEqual((addon.zip_name(), addon.artifact()), (f"Highground-{version}.zip", f"Highground-{version}"))
        for toc in tocs:
            toc.write_text(toc.read_text().replace("Alpha", "beta.2"))
        self.assertEqual((addon.release_type, addon.release_stage, addon.prerelease), ("beta", "beta.2", True))
        self.assertEqual((addon.tag(), addon.curseforge_tag(), addon.wago_tag()),
                         (f"v{version}-beta.2", f"curseforge-v{version}-beta.2", f"wago-v{version}-beta.2"),
                         "a numbered beta has its own tags after the plain beta's")
        for bad in ("nightly", "beta.0", "beta.x", "release.1"):
            for toc in tocs:
                toc.write_text(re.sub(r"^(## X-Release-Type:).*$", rf"\1 {bad}", toc.read_text(), flags=re.M))
            with self.subTest(stage=bad), self.assertRaisesRegex(ValueError, "X-Release-Type"):
                addon.release_type

    def test_conflicting_release_types_cannot_silently_select_a_channel(self):
        folder = self.temp / "Highground"
        folder.mkdir()
        (folder / "Highground.toc").write_text(
            "## Version: 3.7.0\n## X-Release-Type: release\n## X-Release-Type: beta.2\n")
        with self.assertRaisesRegex(ValueError, "X-Release-Type"):
            addons.Addon("Highground", folder).tag()

    def test_differing_toc_fields_fail(self):
        addon = self.copy_addons()["Highground"]
        cata = addon.path / "Highground_Cata.toc"
        cata.write_text(cata.read_text().replace("## Title: Highground", "## Title: Other"))
        with self.assertRaisesRegex(ValueError, "same Title"):
            addon.title


if __name__ == "__main__":
    unittest.main()
