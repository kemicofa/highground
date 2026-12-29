"""Interrupted builds must not replace the previous package or its publication metadata."""
import hashlib
from pathlib import Path
from unittest.mock import patch
import unittest
import zipfile

from support import TempTestCase, addons, build


class RuntimeFilesTests(TempTestCase):
    def test_bindings_includes_are_independent_of_glob_order(self):
        root = self.temp / "addons" / "Example"
        root.mkdir(parents=True)
        addon = addons.Addon("Example", root)
        toc = root / "Example.toc"
        (root / "Bindings.xml").write_text('<Ui><Include file="More.xml"/></Ui>')
        (root / "More.xml").write_text('<Ui><Script file="Handler.lua"/></Ui>')
        (root / "Handler.lua").write_text("-- loaded by the binding")
        for globs in ("*.lua More.xml Bindings.xml", "Bindings.xml More.xml *.lua", "*.xml"):
            with self.subTest(globs=globs):
                toc.write_text(f"## X-Package-Files: {globs}\n")
                self.assertEqual(build.package_files(addon), sorted(p.relative_to(root) for p in root.iterdir()))
        toc.write_text("## X-Package-Files: *.lua\n")
        with self.assertRaisesRegex(ValueError, "unapproved package asset"):
            build.package_files(addon)


class OutputTests(TempTestCase):
    def setUp(self):
        super().setUp()
        self.addon = self.manifest["Highground"]
        self.archive = self.addon.zip_name()
        self.output.mkdir()
        self.originals = {self.archive: b"old zip", "RELEASE_NOTES.md": b"old notes",
                          "SHA256SUMS": b"old sums", "other.zip": b"another saved build"}
        for name, contents in self.originals.items():
            (self.output / name).write_bytes(contents)
        # Keep the real compressor, output filesystem, notes and checksum.
        # Only the list of inputs is reduced for the failure cases.
        files = {"Highground/README.md": self.addon.path / "README.md"}
        inputs = patch.object(build, "package_sources", return_value=files)
        inputs.start()
        self.addCleanup(inputs.stop)

    def contents(self):
        return {p.name: p.read_bytes() for p in self.output.iterdir()}

    def test_compression_failure_keeps_every_previous_file(self):
        with patch.object(zipfile.ZipFile, "writestr", side_effect=OSError("disk full")):
            with self.assertRaisesRegex(OSError, "disk full"):
                build.build(self.addon, self.output)
        self.assertEqual(self.contents(), self.originals)

    def test_notes_failure_leaves_previous_files_and_no_partial_sidecars(self):
        original = Path.write_text

        def write(path, *args, **kwargs):
            if path.name == "RELEASE_NOTES.md":
                raise OSError("no space left")
            return original(path, *args, **kwargs)

        with patch.object(Path, "write_text", write), self.assertRaisesRegex(OSError, "no space"):
            build.build(self.addon, self.output)
        self.assertEqual(self.contents(), self.originals)

    def test_failed_install_restores_overwritten_files_and_removes_new_ones(self):
        original = Path.replace
        for stale_zip in (True, False):
            with self.subTest(stale_zip=stale_zip):
                if not stale_zip:
                    (self.output / self.archive).unlink()
                    del self.originals[self.archive]
                failed = []

                def replace(source, target):
                    if target == self.output / "SHA256SUMS" and not failed:
                        failed.append(target)
                        raise PermissionError("locked checksum")
                    return original(source, target)

                with patch.object(Path, "replace", replace), self.assertRaisesRegex(PermissionError, "locked"):
                    build.build(self.addon, self.output)
                self.assertEqual(self.contents(), self.originals)

    def test_existing_directory_is_never_moved_or_removed(self):
        original = self.output / "RELEASE_NOTES.md"
        original.unlink()
        original.mkdir()
        user_file = original / "keep.txt"
        user_file.write_text("not part of this build")
        with self.assertRaises((IsADirectoryError, ValueError)):
            build.build(self.addon, self.output)
        self.assertEqual(user_file.read_text(), "not part of this build")
        self.assertEqual((self.output / self.archive).read_bytes(), self.originals[self.archive])
        self.assertEqual((self.output / "SHA256SUMS").read_bytes(), self.originals["SHA256SUMS"])

    def test_replace_outputs_without_reading_the_complete_zip_into_memory(self):
        original = Path.read_bytes

        def read(path):
            if path.suffix == ".zip":
                self.fail("stream the ZIP digest in bounded chunks")
            return original(path)

        with patch.object(Path, "read_bytes", read):
            version, archive = build.build(self.addon, self.output)
        self.assertEqual(archive, self.output / self.archive)
        self.assertEqual(version, self.addon.version)
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        self.assertEqual((self.output / "SHA256SUMS").read_text(), f"{digest}  {self.archive}\n")
        self.assertEqual((self.output / "RELEASE_NOTES.md").read_text(), build.release_info(self.addon)[1])
        self.assertEqual((self.output / "other.zip").read_bytes(), self.originals["other.zip"])
        self.assertEqual(set(self.contents()), set(self.originals))


if __name__ == "__main__":
    unittest.main()
