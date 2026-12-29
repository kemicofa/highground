"""Temporary Git tests must not inherit the caller's repository, index or user hooks."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from support import init_git


class GitFixtureTests(unittest.TestCase):
    def test_isolate_temporary_git_and_restore_the_environment(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            caller = root / "caller"
            caller.mkdir()
            init_git(self, caller)
            (caller / "staged").write_text("intact")
            subprocess.run(["git", "add", "staged"], cwd=caller, check=True)
            index = caller / ".git/index"
            snapshot = index.read_bytes()
            hook = {
                "GIT_WORK_TREE": str(caller),
                "GIT_DIR": str(caller / ".git"),
                "GIT_INDEX_FILE": str(index),
                "GIT_CONFIG_COUNT": "1",
                "GIT_CONFIG_KEY_0": "commit.gpgSign",
                "GIT_CONFIG_VALUE_0": "true",
                "KEEP_NON_GIT_SETTING": "preserved",
            }
            with patch.dict(os.environ, hook):
                fixture = root / "another checkout"
                fixture.mkdir()
                case = unittest.TestCase()
                try:
                    init_git(case, fixture)
                    self.assertEqual(os.environ["KEEP_NON_GIT_SETTING"], "preserved")
                    self.assertNotIn("GIT_CONFIG_COUNT", os.environ)
                    (fixture / "example").write_text("temporary")
                    subprocess.run(["git", "add", "-A"], cwd=fixture, check=True)
                    tracked = subprocess.check_output(["git", "ls-files"], cwd=fixture, text=True)
                    self.assertEqual(tracked, "example\n")
                finally:
                    case.doCleanups()
                self.assertEqual(index.read_bytes(), snapshot)
                self.assertEqual((caller / "staged").read_text(), "intact")
                self.assertEqual({key: os.environ[key] for key in hook}, hook)

    def test_cleanup_registered_before_initialization_can_fail(self):
        with patch.dict(os.environ, {"GIT_INDEX_FILE": "caller index"}):
            case = unittest.TestCase()
            try:
                with patch("support.subprocess.run", side_effect=OSError("cannot start Git")):
                    with self.assertRaisesRegex(OSError, "cannot start Git"):
                        init_git(case, "unavailable")
            finally:
                case.doCleanups()
            self.assertEqual(os.environ["GIT_INDEX_FILE"], "caller index")
