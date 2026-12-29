"""Highground owns its features; only the reusable library is linked in."""
import os
import runpy
import unittest

from support import ROOT, TempTestCase, addons

LANGUAGES = ("deDE", "esES", "esMX", "frFR", "itIT", "koKR", "ptBR", "ruRU", "zhCN", "zhTW")


class LayoutTests(unittest.TestCase):
    def test_only_highground_is_a_public_addon(self):
        self.assertEqual(set(addons.load(include_deprecated=True)), {"Highground"})
        expected = {"Highground", "HighgroundBountyData", "HighgroundReputationData", "HighgroundMatchData"}
        expected.update("HighgroundModule" + name for name in
                        ("Arena", "Battlegrounds", "Bounties", "Macros", "Nearby", "Reputation"))
        expected.update("HighgroundLocale" + code[0].upper() + code[1:] for code in LANGUAGES)
        self.assertEqual({p.name for p in (ROOT / "addons").iterdir() if p.is_dir()}, expected)

    def test_library_is_not_an_addon_or_a_legacy_host(self):
        kit = ROOT / "libs/HighgroundKit"
        self.assertTrue((kit / "core/Util.lua").is_file())
        self.assertFalse(list((ROOT / "libs").rglob("*.toc")), "the library has no TOC")
        self.assertFalse((kit / "standalone").exists(), "legacy bootstrap is retired")
        link = ROOT / "addons/Highground/libs"
        self.assertTrue(link.is_symlink())
        self.assertEqual(os.readlink(link), "../../libs/HighgroundKit")

    def test_features_are_owned_directories_without_external_source_links(self):
        features = ROOT / "addons/Highground/features"
        self.assertFalse(features.is_symlink())
        self.assertEqual({p.name for p in features.iterdir()},
                         {"arena", "battlegrounds", "bounties", "macros", "nearby", "reputation"})
        for directory in features.iterdir():
            self.assertTrue(directory.is_dir())
            self.assertFalse(directory.is_symlink(), str(directory))
        for path in features.rglob("*"):
            self.assertFalse(path.is_symlink(), str(path))

    def test_bundle_folders_link_only_license_declared_icon_and_their_catalog(self):
        for directory in (ROOT / "addons").iterdir():
            if not directory.is_dir():
                continue
            self.assertFalse(directory.is_symlink(), str(directory))
            self.assertEqual((directory / "LICENSE").read_bytes(), (ROOT / "LICENSE").read_bytes(), directory.name)
            if directory.name == "Highground":
                continue
            # A language addon (HighgroundLocaleDeDE) loads its catalog (deDE) from the locale folder.
            name = directory.name
            catalog = name[-4:-2].lower() + name[-2:] if name.startswith("HighgroundLocale") else None
            allowed = {"LICENSE": "../../LICENSE", "Icon.tga": "../../libs/HighgroundKit/media/HighgroundIcon.tga"}
            if catalog:
                allowed[f"{catalog}.lua"] = f"../../libs/HighgroundKit/locale/{catalog}.lua"
            for path in directory.rglob("*"):
                if path.is_symlink():
                    relative = path.relative_to(directory).as_posix()
                    self.assertIn(relative, allowed)
                    self.assertTrue(path.is_file(), str(path))
                    self.assertEqual(os.readlink(path), allowed[relative], str(path))


class ClientManifestTests(TempTestCase):
    def setUp(self):
        super().setUp()
        self.folder = self.copy_addons()["Highground"].path
        self.check = runpy.run_path(str(ROOT / "addons/Highground/tests/validate.py"))["runtime_files"]

    def test_feature_commands_and_nested_catalogs_must_load_on_each_client(self):
        for toc in addons.tocs(self.folder):
            original = toc.read_text()
            for name in ("features/nearby/config/Commands.lua", "libs/config/catalog/Arena.lua"):
                with self.subTest(toc=toc.name, name=name):
                    toc.write_text(original.replace(name + "\n", ""))
                    with self.assertRaisesRegex(AssertionError, f"Unloaded modules in {toc.name}.*{name}"):
                        self.check(self.folder)
            toc.write_text(original)

    def test_only_the_retail_manifest_loads_forever_data(self):
        name = "features/battlegrounds/config/forever/Classes.lua"
        toc = self.folder / "Highground_Cata.toc"
        toc.write_text(toc.read_text() + f"\n{name}\n")
        with self.assertRaisesRegex(AssertionError, f"Unexpected modules in {toc.name}.*{name}"):
            self.check(self.folder)

    def test_new_runtime_files_in_nested_folders_and_automatic_bindings(self):
        folder = self.folder / "features/nearby/controls"
        folder.mkdir()
        (folder / "New.lua").write_text("-- loaded by XML")
        (folder / "New.xml").write_text('<Ui><Script file="New.lua"/></Ui>')
        with self.assertRaisesRegex(AssertionError, "Unloaded modules.*controls/New.xml"):
            self.check(self.folder)
        bindings = self.folder / "Bindings.xml"
        bindings.write_text('<Bindings><Include file="features/nearby/controls/New.xml"/></Bindings>')
        self.assertIn("features/nearby/controls/New.lua", self.check(self.folder))

    def test_non_english_catalogs_must_stay_on_demand(self):
        toc = self.folder / "Highground.toc"
        toc.write_text(toc.read_text() + "\nlibs/locale/frFR.lua\n")
        with self.assertRaisesRegex(AssertionError, "Unexpected modules.*frFR.lua"):
            self.check(self.folder)


if __name__ == "__main__":
    unittest.main()
