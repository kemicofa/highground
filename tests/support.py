"""Shared setup for the repository tests: the scripts/ modules and temporary copies.

The scripts import each other as plain modules (python3 scripts/build.py puts
scripts/ on the path); this puts scripts/ on the path for the tests too.
"""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))

import addons  # noqa: E402
import build  # noqa: E402
import curseforge  # noqa: E402
import publish  # noqa: E402
import release_check  # noqa: E402
import wago  # noqa: E402

__all__ = ["ROOT", "addons", "build", "curseforge", "publish", "release_check", "wago", "TempTestCase", "init_git"]

COMMIT = "a" * 40  # a full commit SHA for publish tests


def init_git(test, root):
    """Keep the fixture and all Git calls it triggers inside the temporary repository."""
    # git -C and cwd do not override the repository and index exported by a
    # caller's hook. Keep the clean environment until all fixture reads finish.
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env.update(GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)
    clean = patch.dict(os.environ, env, clear=True)
    clean.start()
    test.addCleanup(clean.stop)
    subprocess.run(["git", "init", "--template=", "-q"], cwd=root, check=True)


class TempTestCase(unittest.TestCase):
    """A test with a temporary folder (self.temp) and an output folder (self.output)."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.temp = Path(temp.name)
        self.output = self.temp / "dist"
        self.manifest = addons.load()

    def copy_addons(self):
        """Editable copies of addons/ and libs/ (links kept, tests left out); returns the manifest."""
        root = self.temp / "source"
        for folder in ("addons", "libs"):
            shutil.copytree(ROOT / folder, root / folder, symlinks=True,
                            ignore=shutil.ignore_patterns("tests", "__pycache__"))
        # Internal addons link to this file outside both copied trees.
        shutil.copy2(ROOT / "LICENSE", root / "LICENSE")
        return addons.load(root)
