"""The shared-files rule (scripts/release_check.py) that keeps the addons in step."""
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from support import TempTestCase, release_check

PUBLISH, WAITING, PUBLISHED = release_check.PUBLISH, release_check.WAITING, release_check.PUBLISHED
BUILDER = "addons/Highground/features/macros/macros/Builder.lua"


class DecideTests(unittest.TestCase):
    versions = {"Highground": "2.27.0", "HighgroundMacros": "0.2.0"}

    def status(self, addon, unpublished, shared_changed):
        return release_check.decide(addon, self.versions, unpublished, shared_changed).status

    def test_shared_change_with_both_bumped_publishes_both(self):
        new = {"Highground": True, "HighgroundMacros": True}
        self.assertEqual(self.status("Highground", new, {"HighgroundMacros": [BUILDER]}), PUBLISH)
        self.assertEqual(self.status("HighgroundMacros", new, {"Highground": [BUILDER]}), PUBLISH)

    def test_shared_change_with_one_bumped_waits_for_the_other(self):
        verdict = release_check.decide("HighgroundMacros", self.versions,
                                       {"Highground": False, "HighgroundMacros": True}, {"Highground": [BUILDER]})
        self.assertEqual(verdict.status, WAITING)
        self.assertIn("waits for Highground", verdict.reason)
        self.assertIn(BUILDER, verdict.reason)
        self.assertEqual(self.status("Highground", {"Highground": True, "HighgroundMacros": False},
                                     {"HighgroundMacros": [BUILDER]}), WAITING)

    def test_changes_one_addon_alone_packages_publish_it_alone(self):
        self.assertEqual(self.status("Highground", {"Highground": True, "HighgroundMacros": False},
                                     {"HighgroundMacros": []}), PUBLISH)
        self.assertEqual(self.status("HighgroundMacros", {"Highground": False, "HighgroundMacros": True},
                                     {"Highground": []}), PUBLISH)

    def test_last_tag_orders_alpha_beta_then_release(self):
        addon = SimpleNamespace(tag_prefix="v")
        for tags, newest in (("v3.2.0 v3.3.0-alpha v3.3.0-beta", "v3.3.0-beta"),
                             ("v3.3.0-beta v3.3.0 v3.3.0-alpha", "v3.3.0"),
                             ("v3.3.0 v3.10.0-alpha v3.9.1", "v3.10.0-alpha"),
                             ("v3.4.0-beta.1 v3.4.0-beta v3.4.0-alpha.3", "v3.4.0-beta.1"),
                             ("v3.4.0-beta.10 v3.4.0-beta.9 v3.4.0-beta", "v3.4.0-beta.10"),
                             ("v3.4.0-beta.2 v3.4.0", "v3.4.0"),
                             ("v3.3.0-rc v3.3.0-pending v3.2.0", "v3.2.0"), ("", None)):
            with self.subTest(tags=tags), patch.object(release_check, "git", return_value=tags):
                self.assertEqual(release_check.last_tag(addon), newest)

    def test_published_version_is_left_alone(self):
        old = {"Highground": False, "HighgroundMacros": False}
        self.assertEqual(self.status("Highground", old, {"HighgroundMacros": [BUILDER]}), PUBLISHED)


class SharedFilesTests(TempTestCase):
    def test_highground_owns_feature_library_and_bundle_sources(self):
        sources = release_check.sources(self.manifest["Highground"])
        self.assertIn(BUILDER, sources)
        self.assertIn("libs/HighgroundKit/ui/kit/Dialog.lua", sources)
        self.assertIn("addons/HighgroundModuleMacros/HighgroundModuleMacros.toc", sources)
        self.assertIn("addons/HighgroundBountyData/HighgroundBountyData.toc", sources)
        self.assertFalse(any(path.startswith("addons/HighgroundMacros/") for path in sources))

    def test_shared_files_are_computed_per_pair(self):
        # A and B share "ab", which changed since B's release. No file is in all
        # three packages, so one intersection over every addon would miss it.
        found = {name: SimpleNamespace(name=name, version="1.0.0", label=lambda: "1.0.0") for name in "ABC"}
        files = {"A": {"ab", "ac", "a"}, "B": {"ab", "b"}, "C": {"ac", "c"}}
        changed = {"ab", "b", "c"}
        with patch.object(release_check, "sources", side_effect=lambda a: files[a.name]), \
                patch.object(release_check, "published", side_effect=lambda a, v: a.name != "A"), \
                patch.object(release_check, "last_tag", side_effect=lambda a: f"{a.name}-v1.0.0"), \
                patch.object(release_check, "changed_since", side_effect=lambda tag, paths: sorted(paths & changed)):
            verdict = release_check.check("A", found)
        self.assertEqual(verdict.status, WAITING)
        self.assertTrue(verdict.reason.startswith("A 1.0.0 waits for B:"), verdict.reason)

    def test_verdict_names_the_exact_stage_being_checked(self):
        addon = self.copy_addons()["Highground"]
        for toc in addon.path.glob("*.toc"):
            lines = [line for line in toc.read_text().splitlines() if not line.startswith("## X-Release-Type:")]
            toc.write_text("\n".join(lines + ["## X-Release-Type: beta.42", ""]))
        with patch.object(release_check, "published", return_value=True) as published:
            verdict = release_check.check("Highground", {"Highground": addon})
        published.assert_called_once_with(addon, addon.version)
        self.assertIn(f"{addon.version}-beta.42 is already published", verdict.reason)

    def test_shared_filenames_with_spaces_and_line_breaks_are_not_split(self):
        paths = ["assets/音 icon.tga", "examples/a\nb.lua"]
        with patch.object(release_check, "git", return_value="\0".join(paths + [""])) as git:
            self.assertEqual(release_check.changed_since("v1", set(paths)), paths)
        self.assertIn("-z", git.call_args.args)
        self.assertIn("--no-renames", git.call_args.args)

    def test_wago_addon_is_published_only_with_its_wago_tag(self):
        def tagged(*args):
            if args[0] == "rev-parse":
                return "same-commit\n" * (len(args) - 1)
            return args[2] if args[2] in tags else ""

        addon = SimpleNamespace(tag=lambda v: f"v{v}", project=None, wago="id",
                                curseforge_tag=lambda v: f"curseforge-v{v}",
                                wago_tag=lambda v: f"wago-v{v}")
        for tags, expected in (({"v1.0.0"}, False), ({"v1.0.0", "wago-v1.0.0"}, True)):
            with self.subTest(tags=tags), \
                    patch.object(release_check, "git", side_effect=tagged):
                self.assertEqual(release_check.published(addon, "1.0.0"), expected)
        plain = SimpleNamespace(tag=lambda v: f"X-v{v}", curseforge_tag=lambda v: f"curseforge-X-v{v}",
                                project="1", wago=None)
        for tags, expected in (({"X-v1.0.0"}, False), ({"X-v1.0.0", "curseforge-X-v1.0.0"}, True)):
            with self.subTest(tags=tags), \
                    patch.object(release_check, "git", side_effect=tagged):
                self.assertEqual(release_check.published(plain, "1.0.0"), expected)

    def test_inconsistent_release_and_upload_tags_block_the_plan(self):
        addon = self.manifest["Highground"]
        with patch.object(release_check, "git", side_effect=["tag", "tag", "tag", "a\nb\na\n"]), \
                self.assertRaisesRegex(ValueError, "must point to the same commit"):
            release_check.published(addon, addon.version)


if __name__ == "__main__":
    unittest.main()
