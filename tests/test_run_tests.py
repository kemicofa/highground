"""The parallel runner must preserve coverage, isolation and failing exit statuses."""
import contextlib
import io
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

from support import ROOT
import run_tests


class RunnerTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.addon = self.root / "addons" / "Example"
        (self.addon / "tests").mkdir(parents=True)
        self.stdout, self.stderr = io.StringIO(), io.StringIO()
        contexts = contextlib.ExitStack()
        self.addCleanup(contexts.close)
        contexts.enter_context(contextlib.redirect_stdout(self.stdout))
        contexts.enter_context(contextlib.redirect_stderr(self.stderr))

    def test_bounded_concurrency_runs_every_suite_and_reports_failures(self):
        source = '''
import json, os, pathlib, sys, time
name = sys.argv[1]
def event(kind):
    with open("events.jsonl", "a") as log:
        log.write(json.dumps([kind, name]) + "\\n")
event("start")
pathlib.Path(name + ".started").touch()
if name in ("a", "b"):
    # A rendezvous verifies real concurrency without a timing speed threshold.
    other = "b" if name == "a" else "a"
    deadline = time.monotonic() + 5
    while not pathlib.Path(other + ".started").exists():
        if time.monotonic() > deadline:
            sys.exit("workers did not overlap")
        time.sleep(0.01)
time.sleep(0.05)
print(name + " stdout")
print(name + " stderr", file=sys.stderr)
event("end")
sys.exit(7 if name == "b" else 0)
'''
        suites = [run_tests.Suite(name, self.root, (sys.executable, "-u", "-c", source, name))
                  for name in ("a", "b", "c", "d", "e")]
        self.assertEqual(run_tests.run_suites(suites, 2), 1)
        active, started, finished = set(), set(), set()
        maximum = 0
        for line in (self.root / "events.jsonl").read_text().splitlines():
            event, name = json.loads(line)
            if event == "start":
                self.assertNotIn(name, started)
                started.add(name)
                active.add(name)
                maximum = max(maximum, len(active))
            else:
                active.remove(name)
                finished.add(name)
        self.assertEqual(maximum, 2)
        self.assertEqual(started, {suite.name for suite in suites})
        self.assertEqual(finished, started)
        for name in started:
            self.assertIn(f"{name} stdout\n{name} stderr\n", self.stdout.getvalue())
        self.assertIn("4 passed, 1 failed", self.stdout.getvalue())
        self.assertIn("FAILED: b", self.stderr.getvalue())

    def test_serial_suites_succeed_in_order(self):
        suites = [run_tests.Suite(name, self.root, (sys.executable, "-c", f"print('{name}')"))
                  for name in ("first", "second")]
        self.assertEqual(run_tests.run_suites(suites, 1), 0)
        self.assertLess(self.stdout.getvalue().index("PASS first"), self.stdout.getvalue().index("PASS second"))
        self.assertIn("2 passed, 0 failed", self.stdout.getvalue())

    def test_summary_repeats_failing_tests_after_all_output(self):
        harness = "print('PASS t: one'); import sys; print('FAIL t: two', file=sys.stderr); sys.exit(1)"
        crash = "import sys; print('noise'); print('lua: x.lua:3: attempt to index nil', file=sys.stderr); sys.exit(1)"
        suites = [run_tests.Suite(name, self.root, (sys.executable, "-c", source))
                  for name, source in (("harness", harness), ("crash", crash), ("fine", "print('ok')"))]
        self.assertEqual(run_tests.run_suites(suites, 1), 1)
        self.assertEqual(self.stderr.getvalue(), "FAILED: harness\n    FAIL t: two\n"
                                                 "FAILED: crash\n    lua: x.lua:3: attempt to index nil\n")
        many = "\n".join(f"FAIL t: {i}" for i in range(12))
        self.assertEqual(run_tests.failure_lines(many), [f"FAIL t: {i}" for i in range(10)] + ["... 2 more"])

    def test_invalid_utf8_output_is_shown_instead_of_stopping_the_runner(self):
        bad = "import sys; sys.stdout.buffer.write(b'FAIL t: caf\\xe9\\n'); sys.exit(1)"
        suites = [run_tests.Suite("bad", self.root, (sys.executable, "-c", bad)),
                  run_tests.Suite("fine", self.root, (sys.executable, "-c", "print('ok')"))]
        self.assertEqual(run_tests.run_suites(suites, 1), 1)
        self.assertIn("FAIL t: caf\ufffd\n", self.stdout.getvalue())
        self.assertIn("== PASS fine", self.stdout.getvalue())
        self.assertIn("FAILED: bad\n    FAIL t: caf\ufffd", self.stderr.getvalue())

    def test_timeout_stops_a_hung_suite_and_continues(self):
        hung = run_tests.Suite("hung", self.root, (sys.executable, "-c", "import time; print('started', flush=True); time.sleep(30)"))
        quick = run_tests.Suite("quick", self.root, (sys.executable, "-c", "print('done')"))
        begun = time.monotonic()
        self.assertEqual(run_tests.run_suites([hung, quick], 1, timeout=0.5), 1)
        self.assertLess(time.monotonic() - begun, 10)
        output = self.stdout.getvalue()
        self.assertIn("== TIMEOUT hung", output)
        self.assertIn("started\nStopped after 0.5s (--timeout).", output)
        self.assertIn("== PASS quick", output)
        self.assertIn("FAILED: hung\n    stopped after 0.5s", self.stderr.getvalue())

    def test_default_timeout_applies_except_under_coverage(self):
        (self.addon / "tests/example_test.lua").touch()
        cases = [([], run_tests.DEFAULT_TIMEOUT), (["--timeout", "5"], 5), (["--timeout", "0"], 0)]
        for args, expected in cases:
            with self.subTest(args=args), patch.object(run_tests, "run_suites", return_value=0) as lua:
                run_tests.main(["--addons-only", *args], root=self.root)
                self.assertEqual(lua.call_args.args[2], expected)
        with patch.object(run_tests, "run_with_coverage", return_value=0) as covered:
            run_tests.main(["--addons-only", "--coverage"], root=self.root)
        self.assertEqual(covered.call_args.args[4], 0)

    def test_expired_worker_exiting_just_before_kill_still_fails(self):
        suite = run_tests.Suite("late", self.root, ("luajit", "example.lua"))
        with patch.object(run_tests.subprocess, "Popen") as start, \
                patch.object(run_tests.time, "perf_counter", side_effect=[0, 0, 2, 2, 2]):
            worker = start.return_value
            worker.poll.side_effect = [None, 0]
            worker.returncode = 0
            self.assertEqual(run_tests.run_suites([suite], 1, timeout=1), 1)
        worker.kill.assert_called_once()
        self.assertIn("== TIMEOUT late", self.stdout.getvalue())
        self.assertIn("0 passed, 1 failed", self.stdout.getvalue())
        self.assertIn("FAILED: late", self.stderr.getvalue())

    def test_harness_output_keeps_passes_and_failures_in_order(self):
        script = self.root / "example_test.lua"
        script.write_text(f"""
local t = dofile({str(ROOT / "tools/harness.lua")!r})("label")
t.test("first", function() t.equal(1, 1, "same") end)
t.test("second", function() t.equal(1, 2, "different") end)
t.test("third", function() t.close(0.1 + 0.2, 0.3, "close") end)
t.finish("Example: " .. t.tests .. " tests")
""")
        with open(self.root / "output.txt", "w") as output:
            status = subprocess.call(["luajit", str(script)], stdout=output, stderr=subprocess.STDOUT)
        lines = (self.root / "output.txt").read_text().splitlines()
        self.assertEqual(status, 1)
        self.assertEqual(lines[0], "PASS label: first")
        self.assertEqual(lines[1], "FAIL label: second")
        self.assertIn("different: expected 2, got 1", lines[2])
        self.assertEqual(lines[-2:], ["PASS label: third", "Example: 3 tests"])
        script.write_text(f"dofile({str(ROOT / 'tools/harness.lua')!r})().finish()\n")
        self.assertEqual(subprocess.call(["luajit", str(script)], stdout=subprocess.DEVNULL), 1,
                         "a suite that ran nothing fails")

    def test_harness_assertions_only_format_failures_and_allow_missing_messages(self):
        script = self.root / "assertions.lua"
        script.write_text("""
local t = dofile(arg[1])("examples")
local opaque = setmetatable({}, { __tostring = function() error("unexpected formatting") end })
t.test("equal", function() t.equal(false, false) end)
t.test("numeric", function() t.close(0.1 + 0.2, 0.3) end)
t.test("fallback", function() t.close(nil, nil) end)
t.test("opaque", function() t.equal(opaque, opaque, "same object") end)
t.test("mismatch", function() t.equal(opaque, nil) end)
t.test("far", function() t.close(1, 2) end)
t.test("after", function() t.equal(t.checks, 6, "one check per comparison") end)
t.finish(t.checks .. " checks, " .. t.failures .. " failures")
""")
        result = subprocess.run(["luajit", str(script), str(ROOT / "tools/harness.lua")],
                                text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.assertEqual(result.returncode, 1)
        self.assertNotIn("unexpected formatting", result.stdout)
        self.assertRegex(result.stdout, r"assertions\.lua:\d+: expected nil, got <table>")
        self.assertIn("expected 2, got 1", result.stdout)
        self.assertEqual(result.stdout.splitlines()[-2:], ["PASS examples: after", "7 checks, 2 failures"])

    def test_harness_keeps_running_after_opaque_errors_and_strict_numeric_failures(self):
        script = self.root / "errors.lua"
        script.write_text("""
local t = dofile(arg[1])()
local opaque = setmetatable({}, { __tostring = function() error("cannot format") end })
t.test("raised object", function() error(opaque) end)
t.test("nan", function() t.close(0/0, 0, "not finite") end)
t.test("boundary", function() t.close(0, 0.5, "boundary", 0.5) end)
t.test("inside", function() t.close(0, 0.49, nil, 0.5) end)
t.finish(t.checks .. " checks, " .. t.failures .. " failures")
""")
        result = subprocess.run(["luajit", str(script), str(ROOT / "tools/harness.lua")],
                                text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.assertEqual(result.returncode, 1)
        self.assertIn("FAIL raised object\n<table>", result.stdout)
        self.assertIn("not finite: expected 0, got ", result.stdout)
        self.assertIn("boundary: expected 0.5, got 0", result.stdout)
        self.assertEqual(result.stdout.splitlines()[-2:], ["PASS inside", "3 checks, 3 failures"])

    def test_simulation_discovery_covers_every_registered_group_once(self):
        addon = ROOT / "addons/Highground"
        groups = subprocess.check_output(["luajit", "tests/simulation_test.lua", "--list-groups"],
                                         cwd=addon, text=True).splitlines()
        scenarios = {path.stem for path in (addon / "tests/simulation/scenarios").glob("*.lua")}
        self.assertEqual(len(groups), len(set(groups)))
        self.assertEqual(set(groups), scenarios)
        suites = run_tests.lua_suites(addon, True)
        simulations = [suite for suite in suites if suite.command[1] == "tests/simulation_test.lua"]
        self.assertEqual([suite.command[2] for suite in simulations], groups)
        ordinary = {path.name for path in (addon / "tests").glob("*_test.lua")} - {"simulation_test.lua"}
        self.assertEqual({Path(suite.command[1]).name for suite in suites if len(suite.command) == 2}, ordinary)
        self.assertEqual(len(suites), len(groups) + len(ordinary))
        serial = run_tests.lua_suites(addon, False)
        self.assertEqual(len(serial), len(ordinary) + 1)
        self.assertTrue(all(len(suite.command) == 2 for suite in serial))

    def test_invalid_group_discovery_fails_instead_of_skipping_tests(self):
        for output in ("", "match\nmatch\n", "\n"):
            with self.subTest(output=output), patch.object(run_tests.subprocess, "check_output", return_value=output):
                with self.assertRaisesRegex(ValueError, "Simulation group discovery"):
                    run_tests.lua_suites(ROOT / "addons/Highground", True)

    def test_validation_failure_prevents_lua_and_repository_tests(self):
        (self.addon / "tests/validate.py").write_text("raise SystemExit(3)\n")
        with patch.object(run_tests, "run_suites") as lua, patch.object(run_tests.subprocess, "call") as repository:
            with self.assertRaises(subprocess.CalledProcessError):
                run_tests.main(["--jobs", "2"], root=self.root)
        lua.assert_not_called()
        repository.assert_not_called()

    def test_modes_run_repository_once_and_only_after_lua_success(self):
        (self.addon / "tests/example_test.lua").touch()
        cases = [([], 0, 1, 1), (["--addons-only"], 0, 1, 0), (["--repository-only"], 0, 0, 1),
                 ([], 1, 1, 0)]
        for args, lua_status, lua_calls, repository_calls in cases:
            with self.subTest(args=args, status=lua_status), \
                    patch.object(run_tests, "run_suites", return_value=lua_status) as lua, \
                    patch.object(run_tests.subprocess, "call", return_value=0) as repository:
                self.assertEqual(run_tests.main(args, root=self.root), lua_status)
                self.assertEqual(lua.call_count, lua_calls)
                self.assertEqual(repository.call_count, repository_calls)

    def test_invalid_arguments_fail_before_running_tests(self):
        cases = [["--jobs", "0"], ["--jobs", "-1"], ["--jobs", "many"], ["--timeout", "-1"], ["--timeout", "soon"],
                 ["--timeout", "nan"], ["--timeout", "inf"], ["--timeout", "1e9999"],
                 ["--repository-only", "Example"], ["../outside"], ["Example", "Example"],
                 ["--repository-only", "--addons-only"]]
        for args in cases:
            with self.subTest(args=args), patch.object(run_tests, "run_suites") as lua:
                with self.assertRaises(SystemExit) as error:
                    run_tests.main(args, root=self.root)
                self.assertNotEqual(error.exception.code, 0)
                lua.assert_not_called()

    @unittest.skipUnless(os.name == "posix", "POSIX signals")
    def test_cancellation_terminates_and_reaps_the_worker(self):
        child = ("import os,pathlib,time; p=pathlib.Path('worker.tmp'); p.write_text(str(os.getpid())); "
                 "p.rename('worker.pid'); time.sleep(30)")
        driver = """
import pathlib, signal, sys
sys.path.insert(0, sys.argv[1])
import run_tests
signal.signal(signal.SIGTERM, signal.default_int_handler)
try:
    run_tests.run_suites([run_tests.Suite('waiting', pathlib.Path.cwd(), (sys.executable, '-c', sys.argv[2]))], 2)
except KeyboardInterrupt:
    sys.exit(130)
"""
        process = subprocess.Popen([sys.executable, "-c", driver, str(ROOT / "scripts"), child],
                                   cwd=self.root, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        try:
            deadline = time.monotonic() + 5
            while not (self.root / "worker.pid").exists():
                if time.monotonic() > deadline or process.poll() is not None:
                    self.fail("worker did not start")
                time.sleep(0.01)
            worker = int((self.root / "worker.pid").read_text())
            process.terminate()
            _, stderr = process.communicate(timeout=5)
            self.assertEqual(process.returncode, 130, stderr)
            with self.assertRaises(ProcessLookupError):
                os.kill(worker, 0)
        finally:
            if process.poll() is None:
                process.kill()
            process.communicate(timeout=5)


if __name__ == "__main__":
    unittest.main()
