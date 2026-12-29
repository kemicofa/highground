"""Markdown link checker behavior and the repository's own documentation links."""
import importlib.util
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("check_links", ROOT / "scripts/check_links.py")
links = importlib.util.module_from_spec(spec)
spec.loader.exec_module(links)


class LinkCheckTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="highground-links-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def problems(self):
        return links.check(self.root, ["."])

    def test_github_heading_slugs(self):
        self.assertEqual(links.slug("Estimated specs (Cata)"), "estimated-specs-cata")
        self.assertEqual(links.slug("Spell ranks (WoW Forever)"), "spell-ranks-wow-forever")
        self.assertEqual(links.slug("`/hg` → **Addons**"), "hg--addons")
        self.assertEqual(links.slug("Run [tests](x.md) & checks"), "run-tests--checks")
        self.assertEqual(links.slug("_Quick_ __calls__ and `snake_case`"), "quick-calls-and-snake_case")
        self.assertEqual(links.slug("Bounties &amp; claims"), "bounties--claims")
        self.assertEqual(links.slug("Keep snake_case words"), "keep-snake_case-words")

    def test_valid_files_directories_and_anchors(self):
        self.write("docs/guide.md", "# Guide\n\n## Set up\n\n## Set up\n\n<a id=\"custom\"></a>\n")
        self.write("src/code.lua", "return true\n")
        self.write("README.md", "\n".join([
            "[guide](docs/guide.md) [dir](src/) [code](src/code.lua#L1)",
            "[first](docs/guide.md#set-up) [second](docs/guide.md#set-up-1)",
            "[html](docs/guide.md#custom) [self](#readme) [web](https://example.com/x.md)",
            "[mail](mailto:a@example.com) ![image](src/code.lua \"title\")",
            "[ref]: docs/guide.md#guide",
            "# Readme",
        ]))
        self.assertEqual(self.problems(), [])

    def test_missing_files_and_anchors_are_reported(self):
        self.write("docs/guide.md", "# Guide\n")
        self.write("README.md", "[a](docs/missing.md)\n[b](docs/guide.md#nope)\n[c](#absent)\n")
        self.assertEqual(self.problems(), [
            "README.md:1: missing docs/missing.md",
            "README.md:2: no heading for #nope in docs/guide.md#nope",
            "README.md:3: no heading for #absent in #absent",
        ])

    def test_code_is_ignored(self):
        self.write("README.md", "`[a](missing.md)`\n\n```md\n[b](missing.md)\n```\n\n~~~\n## Not a heading\n~~~\n[c](#not-a-heading)\n")
        self.assertEqual(self.problems(), ["README.md:10: no heading for #not-a-heading in #not-a-heading"])

    def test_examples_cannot_hide_real_links_or_create_fake_anchors(self):
        self.write("README.md", "\n".join([
            'Example: `<a id="example"></a>` and `<!--`.',
            "[broken](missing.md)",
            "[anchor](#example)",
        ]))
        self.assertEqual(self.problems(), [
            "README.md:2: missing missing.md",
            "README.md:3: no heading for #example in #example",
        ])

    def test_setext_headings_and_mixed_case_html_ids(self):
        self.write("guide.md", "Setext title\n============\n\nSecond part\n---\n\n<a id=\"MixedCase\"></a>\n")
        self.write("README.md", "[a](guide.md#setext-title) [b](guide.md#second-part) [c](guide.md#MixedCase)\n")
        self.assertEqual(self.problems(), [])

    def test_html_links_are_checked(self):
        self.write("README.md", '<a href="missing.md">a</a> <img src="logo.png" alt=""> <a href="https://example.com">b</a>\n')
        self.assertEqual(self.problems(), ["README.md:1: missing missing.md", "README.md:1: missing logo.png"])

    def test_comments_and_indented_code_are_ignored(self):
        self.write("README.md", "\n".join([
            "<!-- [a](missing.md) -->",
            "<!--",
            "[b](missing.md)",
            "-->",
            "",
            "    [c](missing.md)",
            "",
            "- List item",
            "    [d](also-missing.md)",
            "",
        ]))
        self.assertEqual(self.problems(), ["README.md:9: missing also-missing.md"])

    @unittest.skipUnless(hasattr(os, "symlink"), "symlinks unavailable")
    def test_links_through_symlinks_are_reported(self):
        self.write("source/file.lua", "return true\n")
        (self.root / "addon").mkdir()
        os.symlink("../source", self.root / "addon/libs")
        self.write("addon/README.md", "[linked](libs/file.lua) [source](../source/file.lua)\n")
        self.assertEqual(self.problems(), [
            "addon/README.md:1: libs/file.lua passes through symlink addon/libs; link its source path",
        ])

    def test_literal_comments_and_fence_like_code_stay_inside_examples(self):
        self.write("README.md", "\n".join([
            '    <!-- [ignored](missing.md)',
            "",
            "```txt <!--",
            "``` with text",
            "[ignored](example.md)",
            "```",
            "[one](one.md)",
            "~~~",
            "~~~~x",
            "[ignored](example.md)",
            "~~~~  ",
            "[two](two.md)",
            "```inline``` [three](three.md)",
        ]))
        self.assertEqual(self.problems(), [
            "README.md:7: missing one.md", "README.md:12: missing two.md", "README.md:13: missing three.md",
        ])

    def test_comments_and_inline_code_respect_the_first_opener(self):
        self.write("README.md", "\n".join([
            'A ``literal ` <!-- marker`` [one](one.md) <!-- `',
            '[ignored](example.md)',
            '--> [two](two.md) <!-- ` --> [three](three.md)',
            '`<a name="example"></a>`',
            '[anchor](#example)',
        ]))
        self.assertEqual(self.problems(), [
            "README.md:1: missing one.md", "README.md:3: missing two.md",
            "README.md:3: missing three.md", "README.md:5: no heading for #example in #example",
        ])

    def test_heading_suffixes_avoid_collisions_and_accept_a_bom(self):
        self.write("docs.md", "\ufeff# API\n## API-1\n### API\n\nAPI-1\n---\n\n# Use `<tag>`\n")
        self.write("index.md", "[a](docs.md#api) [b](docs.md#api-1) [c](docs.md#api-2) "
                   "[d](docs.md#api-1-1) [e](docs.md#use-tag)")
        self.assertEqual(self.problems(), [])

    def test_missing_or_unreadable_inputs_are_reported(self):
        (self.root / "bad.md").write_bytes(b"\xff")
        self.assertEqual(links.check(self.root, ["absent.md"]), ["absent.md: missing source"])
        self.assertEqual(links.check(self.root, ["docs"]), ["docs: missing source"])
        self.assertEqual(links.check(self.root, ["bad.md"]), ["bad.md: cannot read Markdown source"])
        self.write("README.md", "[bad](bad.md#test)")
        self.assertEqual(links.check(self.root, ["README.md"]), ["bad.md: cannot read Markdown source"])

    def test_paths_stay_inside_the_root_including_encoded_parent_segments(self):
        self.write("outside.md", "# Outside")
        self.write("docs/page.md", "[a](../outside.md) [b](%2e%2e/outside.md#outside) [c](/page.md)\n")
        root = self.root / "docs"
        self.assertEqual(links.check(root, ["."]), [
            "page.md:1: ../outside.md leaves the repository",
            "page.md:1: %2e%2e/outside.md#outside leaves the repository",
        ])
        self.assertEqual(links.check(root, ["../outside.md"]), ["../outside.md: source leaves the repository"])
        self.assertEqual(links.check(root, [str(self.root / "outside.md")]),
                         [f"{self.root}/outside.md: source leaves the repository"])

    @unittest.skipUnless(hasattr(os, "symlink"), "symlinks unavailable")
    def test_selection_and_normalization_never_follow_symlinks(self):
        self.write("docs/source.md", "[hidden](missing.md)")
        self.write("README.md", "[a](alias/../README.md) [b](broken.md)")
        (self.root / "alias").symlink_to("docs", target_is_directory=True)
        (self.root / "copy.md").symlink_to("docs/source.md")
        (self.root / "broken.md").symlink_to("missing.md")
        self.assertEqual(links.check(self.root, ["alias"]), ["alias: source passes through symlink alias"])
        self.assertEqual(links.check(self.root, ["copy.md"]), ["copy.md: source passes through symlink copy.md"])
        self.assertEqual(links.check(self.root, ["README.md"]), [
            "README.md:1: alias/../README.md passes through symlink alias; link its source path",
            "README.md:1: broken.md passes through symlink broken.md; link its source path",
        ])

    @patch.dict(os.environ, {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}, clear=True)
    def test_default_scan_reports_missing_tracked_files_and_ignores_untracked_files(self):
        subprocess.run(["git", "init", "-q"], cwd=self.root, check=True)
        self.write("docs/one file.md", "[check](two.md#two)")
        self.write("docs/two.md", "# Two")
        subprocess.run(["git", "add", "docs"], cwd=self.root, check=True)
        self.write("scratch.md", "[ignored](example.md)")
        self.assertEqual(links.check(self.root), [])
        (self.root / "docs/two.md").unlink()
        self.assertEqual(links.check(self.root), [
            "docs/two.md: missing source", "docs/one file.md:1: missing two.md#two",
        ])

    def test_directory_selection_skips_build_output_and_deduplicates_files(self):
        self.write("README.md", "[a](%00foo.md) [b](missing.md)")
        self.write("dist/example.md", "[ignored](example.md)")
        self.assertEqual(links.check(self.root, ["README.md", ".", "./README.md"]), [
            "README.md:1: %00foo.md contains a null byte", "README.md:1: missing missing.md",
        ])

    def test_repository_documentation_links(self):
        self.assertEqual(links.check(ROOT), [])


if __name__ == "__main__":
    unittest.main()
