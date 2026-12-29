"""The package builder, lint and simulator must see the same runtime files."""
import json
from pathlib import Path
import subprocess
import sys

from support import ROOT, TempTestCase, addons, build

sys.path.insert(0, str(ROOT / "tools" / "lint"))
import lint  # noqa: E402
import manifests  # noqa: E402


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

    def simulate(self, code, *, client="retail", cwd=None, battleground=False):
        runtime = ROOT / "tools" / "wowsim" / ("battleground" if battleground else "") / "runtime.lua"
        lua = f"local new, client = dofile({json.dumps(str(runtime))}), '{client}'\n{code}"
        result = subprocess.run(["luajit", "-"], input=lua, cwd=cwd or self.base, capture_output=True,
                                text=True, timeout=20)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.splitlines()

    def test_fixture_order_metadata_and_only_external_scripts(self):
        (self.base / "ui/Main.xml").write_text("""
            <Ui xmlns:b="urn:fixture">
              <!-- <Script file="old.lua"/> -->
              <Texture file="image.tga"/>
              <Script><![CDATA[print('<Include file="missing.xml"/>')]]></Script>
              <b:Include hint="ignore file='bad.xml' > old" file = 'layout\\Screen.xml'/>
              <Script file="Done&amp;Ready.lua"/>
            </Ui>""")
        (self.base / "ui/layout/Controls.lua").write_text("local name, ns = ...; ns.owner = name")
        (self.base / "ui/Done&Ready.lua").write_text("local name, ns = ...; assert(name == ns.owner)")
        self.toc.write_text(self.toc.read_text() + "  ## SavedVariables : A, B\n##SavedVariablesPerCharacter:\tC\n")
        self.assertEqual(lint.saved_variables(self.base, self.toc.name), {"A", "B", "C"})
        order = ["ui/Main.xml", "ui/layout/Screen.xml", "ui/layout/Controls.lua", "ui/Done&Ready.lua"]
        self.assertEqual(build.package_files(addons.Addon("Sample", self.base)),
                         sorted(map(Path, [self.toc.name, *order])))
        loaded = self.simulate("""
            local sim = new(client, {}, function(s) s.addon = "Sample" end)
            assert(sim.env.C_AddOns.GetAddOnMetadata("Sample", "Title") == "Sample")
            for _, name in ipairs(sim.loaded) do print(name) end
        """)
        self.assertEqual(loaded, order)

    def test_repeated_loads_across_xml_and_toc_aliases_are_errors_per_client(self):
        toc = self.toc.read_text()
        addon = addons.Addon("Sample", self.base)
        (self.base / "Sample_Cata.toc").write_text(toc)
        self.assertEqual(len(build.package_files(addon)), 5, "distinct clients can share modules")
        for extra in ("ui//Main.xml", "ui/layout/Controls.lua", "./ui/layout/Screen.xml"):
            with self.subTest(extra=extra):
                self.toc.write_text(toc + extra + "\n")
                with self.assertRaisesRegex(AssertionError, "Duplicate"):
                    lint.loaded_files(self.base, lint.toc_entries(self.base, self.toc.name))
                with self.assertRaisesRegex(ValueError, "Duplicate"):
                    build.package_files(addon)
                self.assert_rejected_in_simulator("Duplicate")

    def assert_rejected_in_simulator(self, message):
        self.simulate(f"""
            local ok, err = pcall(new, client, {{}}, function(s) s.addon = "Sample" end)
            assert(not ok and tostring(err):find("{message}", 1, true), tostring(err))
        """)

    def test_unusable_xml_fails_before_the_archive_or_simulation_is_accepted(self):
        for tag, issue in [
            ('<Include file=".\\Main.xml"/>', "cyclic"),
            ('<Script file="..\\other.lua"/>', "escapes"),
            ('<Include file="C:\\outside.xml"/>', "escapes"),
            ('<Script file="/test.lua"/>', "escapes"),
            ('<Include file="wrong.lua"/>', "Invalid Include"),
            ('<Script file="wrong.xml"/>', "Invalid Script"),
            ('<Include/>', "empty"),
        ]:
            with self.subTest(tag=tag):
                (self.base / "ui/Main.xml").write_text("<Ui>" + tag + "</Ui>")
                with self.assertRaisesRegex(AssertionError, issue):
                    lint.dependencies(self.base, "ui/Main.xml")
                with self.assertRaisesRegex(ValueError, issue):
                    build.package_files(addons.Addon("Sample", self.base))
                self.assert_rejected_in_simulator(issue)
        (self.base / "ui/Main.xml").write_text("<Ui>")
        with self.assertRaisesRegex(AssertionError, "Invalid XML in ui/Main.xml"):
            lint.dependencies(self.base, "ui/Main.xml")

    def test_bindings_and_extras_do_not_mask_runtime_loads(self):
        (self.base / "Bindings.xml").write_text('<Bindings><Script file="Extra.lua"/></Bindings>')
        (self.base / "Extra.lua").write_text("")
        original = self.toc.read_text()
        for extra in ("", "Bindings.xml\n"):
            self.toc.write_text(original + extra)
            with self.assertRaisesRegex(ValueError, "list Bindings.xml"):
                build.package_files(addons.Addon("Sample", self.base))
        initial = original + "## X-Package-Files: *.lua Bindings.xml\n"
        self.toc.write_text(initial)
        addon = addons.Addon("Sample", self.base)
        self.assertIn(Path("Extra.lua"), build.package_files(addon))
        self.toc.write_text(initial + "Extra.lua\n")
        with self.assertRaisesRegex(ValueError, "Duplicate.*Extra.lua"):
            build.package_files(addon)

    def test_an_indented_icon_field_with_a_bom_uses_the_same_approved_reader(self):
        # Internal addon icons have no Lua reader, just the addon-list metadata.
        addon = self.copy_addons()["Highground"].path.parent / "HighgroundMatchData"
        toc = addon / "HighgroundMatchData.toc"
        lines = toc.read_text().splitlines()
        icon = next(line for line in lines if line.startswith("## IconTexture:"))
        lines.remove(icon)
        lines.insert(0, icon.replace("## IconTexture:", "\ufeff  ##\tIconTexture :"))
        toc.write_text("\n".join(lines))
        self.assertIn(Path("Icon.tga"), build.package_files(addons.Addon(addon.name, addon)))

    def test_failed_load_can_retry_with_a_fresh_namespace_then_fires_once(self):
        sibling = self.base.parent / "Optional"
        sibling.mkdir()
        (sibling / "Optional.toc").write_text("\ufeff## SavedVariables: Store\n## SavedVariablesPerCharacter: Personal\n"
                                              " # Ignore me\nFolder.xml\n")
        (sibling / "Folder.xml").write_text("<Ui><Script file='Init.lua'/></Ui>")
        (sibling / "Init.lua").write_text("""
            local name, ns = ...
            assert(name == "Optional" and ns.owner == nil and Store == nil)
            ns.owner = name
            assert(Allow, "fixture failed")
            local f = CreateFrame("Frame")
            f:RegisterEvent("ADDON_LOADED")
            f:SetScript("OnEvent", function(_, _, who)
              assert(who == name and Store.id == 1 and Personal.id == 2)
              ns.count = (ns.count or 0) + 1
            end)
        """)
        self.simulate("""
            local sim = new(client, {}, function(s)
                s.addon, s.addonSaved = "Sample", { Store = { id = 1 }, Personal = { id = 2 } }
            end)
            local api = sim.env.C_AddOns
            local ok, reason = pcall(api.LoadAddOn, "Optional")
            assert(not ok and tostring(reason):find("fixture failed"), tostring(reason))
            assert(not api.IsAddOnLoaded("Optional"))
            sim.env.Allow = true
            assert(api.LoadAddOn("Optional") and api.LoadAddOn("Optional"))
            assert(api.IsAddOnLoaded("Optional") and sim.addons.Optional.count == 1)
            assert(sim.addons.Optional.owner == "Optional" and sim.ns.owner == nil and #sim.loaded == 3)
        """)

    def test_client_specific_sibling_and_recursive_load_cleanup(self):
        sibling = self.base.parent / "Optional"
        sibling.mkdir()
        (self.base / "Sample_Cata.toc").write_text(self.toc.read_text())
        for suffix, title in [("", "Modern"), ("_Cata", "Classic")]:
            (sibling / f"Optional{suffix}.toc").write_text(f"## Title: {title}\nRun.lua\n")
        (sibling / "Run.lua").write_text("""
            local name, ns = ...
            if not CanRun then C_AddOns.LoadAddOn(name) end
            ns.title = C_AddOns.GetAddOnMetadata(name, "Title")
        """)
        for client in ("cata", "retail", "forever"):
            with self.subTest(client=client):
                self.simulate("""
                    local sim = new(client, {}, function(s) s.addon = "Sample" end)
                    local api = sim.env.C_AddOns
                    local ok, err = pcall(api.LoadAddOn, "Optional")
                    assert(not ok and tostring(err):find("Recursive addon load"), tostring(err))
                    assert(not api.IsAddOnLoaded("Optional"))
                    sim.env.CanRun = true
                    assert(api.LoadAddOn("Optional"))
                    assert(sim.addons.Optional.title == (client == "cata" and "Classic" or "Modern"))
                    assert(api.GetAddOnMetadata("Sample", "Title") == "Sample")
                """, client=client)

    def test_shipped_client_order_matches_simulator_and_archive(self):
        addon = self.manifest["Highground"]
        expected = set()
        for client in ("retail", "cata", "forever"):
            with self.subTest(client=client):
                toc = addon.path / ("Highground_Cata.toc" if client == "cata" else "Highground.toc")
                entries = [*manifests.toc_entries(toc), Path("Bindings.xml")]
                order = manifests.load_order(addon.path, entries)
                paths = self.simulate("""
                    local sim = new(client, {})
                    for _, path in ipairs(sim.loaded) do print(path) end
                """, client=client, cwd=addon.path, battleground=True)
                self.assertEqual(paths, [path.as_posix() for path in order])
                self.assertEqual(set(paths), lint.loaded_files(addon.path, entries))
                expected.update(order)
        runtime = {p for p in build.package_files(addon) if p.suffix in {".lua", ".xml"}}
        self.assertEqual(runtime, expected)
