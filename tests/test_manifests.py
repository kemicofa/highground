"""The package builder, lint and simulator must see the same runtime files."""
import sys

from support import ROOT, TempTestCase

sys.path.insert(0, str(ROOT / "tools" / "lint"))
import lint  # noqa: E402


class ManifestTests(TempTestCase):
    def setUp(self):
        super().setUp()
        self.base = self.temp / "addons" / "Sample"
        ui = self.base / "ui"
        (ui / "layout").mkdir(parents=True)
        self.toc = self.base / "Sample.toc"
        self.toc.write_text("\ufeff  ## Title: Sample\n  # comment\n .\\ui\\Main.xml\n")
        (ui / "Main.xml").write_text('<Ui><Include file="layout\\Screen.xml"/></Ui>')
        (ui / "layout" / "Screen.xml").write_text('<Ui><Script file="./Controls.lua"/></Ui>')
        (ui / "layout" / "Controls.lua").write_text("")

    def test_normalize_entries_and_nested_xml_before_checking_for_unloaded_modules(self):
        entries = lint.toc_entries(self.base, self.toc.name)
        self.assertEqual(entries, ["ui/Main.xml"])
        self.assertEqual(lint.loaded_files(self.base, entries),
                         {"ui/Main.xml", "ui/layout/Screen.xml", "ui/layout/Controls.lua"})
