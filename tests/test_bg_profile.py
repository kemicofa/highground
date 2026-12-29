"""scripts/bg_profile.py: reading /hg bg profiler recordings from SavedVariables."""
import contextlib
import io
import json
from pathlib import Path
import tempfile
import unittest

from support import ROOT  # noqa: F401  (puts scripts/ on the path)
import bg_profile

SAVED = r'''
HighgroundDB = {
	["other"] = {
		["quote\"d"] = "a\\b\nc\195\169",
		["big"] = 1e+20,
		["neg"] = -3,
		[7] = true,
	},
	["bgProfiles"] = {
		{
			["map"] = {
				["name"] = "Arathi Basin",
				["id"] = "arathi_basin",
				["kind"] = "nodes",
			},
			["locale"] = "deDE",
			["stop"] = "left",
			["duration"] = 95.5,
			["dropped"] = 0,
			["stages"] = {
				["timers"] = {
					["calls"] = 40,
					["ms"] = 12.5,
					["maxMS"] = 1.25,
				},
			},
			["errors"] = {
				"12.0 timers: boom", -- [1]
			},
			["rows"] = {
				"0.0 start entered map=Arathi Basin inst=529 tracked=true runtime=0", -- [1]
				"3.0 chat A Buddy hat den Stall angegriffen! => Buddy has assaulted the Stables!", -- [2]
				"4.0 chat N Die Schlacht hat begonnen!", -- [3]
				"5.0 node Stables owner=- assault=A capLeft=60.0 icon=9 gy=true", -- [4]
				"10.0 wave exact H Farm at=4.0 err=0.5 kept=true was=cap", -- [5]
				"40.0 wave exact H Farm at=3.0 err=-4.0 kept=true was=exact", -- [6]
				"41.0 obj WIN:A:1500 - 900:120.0 | CAP:A:Stables:24.0", -- [7]
				"52.0 me healer left=8.0 gyNext=9.0 gy=Farm Graveyard", -- [8]
				"60.0 me rez after=12.0 healerErr=0.2 gyErr=-1.0 gy=Farm Graveyard", -- [9]
				"65.0 node Stables owner=A assault=- capLeft=- icon=10 gy=true", -- [10]
				"66.0 node Mine owner=- assault=A capLeft=60.0 icon=17 gy=true", -- [11]
				"70.0 wave exact H  at=-0.2 err=9.0 kept=true was=exact", -- [12]
				"71.0 gy H  next=30.8 est=false conf=exact votes=-", -- [13]
				"75.0 node Mine owner=- assault=H capLeft=60.0 icon=19 gy=true", -- [14]
				"76.0 node Farm owner=H assault=A capLeft=60.0 icon=32 gy=true", -- [15]
				"86.0 node Farm owner=H assault=- capLeft=- icon=35 gy=true", -- [16]
				"88.0 wave shared H Farm at=5.0 err=0.3 kept=false was=exact", -- [17]
				"90.0 match complete winner=1 mine=A duration=95 runtime=95000", -- [18]
				"95.5 end left", -- [19]
			},
		}, -- [1]
	},
}
HighgroundCharDB = nil
'''


class BgProfileTests(unittest.TestCase):
    def saved(self, text=SAVED) -> Path:
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        path = Path(temp.name) / "Highground.lua"
        path.write_text(text, encoding="utf-8")
        return path

    def test_sparse_sessions_and_rows_keep_numeric_order(self):
        path = self.saved("""
            HighgroundDB = { bgProfiles = {
              [900000000] = { rows = { "3.0 end left" } },
              [2] = { rows = { [8] = "2.0 end stopped", [4] = "1.0 start command", extra = "bad" } },
              extra = { rows = { "4.0 start stray" } },
            } }
        """)
        sessions = bg_profile.load_sessions(path)
        self.assertEqual(len(sessions), 2)
        self.assertEqual(list(bg_profile.rows(sessions[0])), [(1, "start", "command"), (2, "end", "stopped")])
        self.assertEqual(list(bg_profile.rows(sessions[1])), [(3, "end", "left")])

    def test_import_only_keeps_the_requested_branch_and_does_not_skip_syntax_errors(self):
        doc = bg_profile.Parser(SAVED).document(("HighgroundDB", "bgProfiles"))
        self.assertEqual(list(doc), ["HighgroundDB"])
        self.assertEqual(list(doc["HighgroundDB"]), ["bgProfiles"])
        self.assertEqual(doc["HighgroundDB"]["bgProfiles"], bg_profile.Parser(SAVED).document()["HighgroundDB"]["bgProfiles"])
        with self.assertRaises(ValueError):
            bg_profile.load_sessions(self.saved(SAVED + "Other = { a = 1, b = "))

    def test_escaped_bytes_bom_and_split_utf8_at_old_row_limit(self):
        path = self.saved()
        path.write_bytes(b'\xef\xbb\xbfHighgroundDB = { bgProfiles = { { rows = { '
                         b'"0.0 chat \\195\\169\\n\\t\\"\\\\", "1.0 chat old \xe7" } } } };')
        self.assertEqual(bg_profile.load_sessions(path)[0]["rows"], ['0.0 chat é\n\t"\\', '1.0 chat old \ufffd'])

    def test_mixed_tables_keep_usable_counts_stages_and_errors(self):
        session = {
            "map": 8, "duration": float("inf"),
            "counts": {"chat": 2, "garbage": [], 2: 99, "negative": -1, "boolean": False},
            "rows": {2: "0.5 wave exact H Farm at=0.1 err=nan", 5: "9" * 800 + " end left"},
            "stages": {"ok": {"ms": 3.5, "calls": 2, "maxMS": 2}, "bad": {"calls": [], "ms": "unknown"},
                       "fractional": {"ms": 2, "calls": 1.5, "maxMS": 1}, 5: {"ms": 1, "calls": 1, "maxMS": 1}},
            "errors": {12: "second", 1: "first", 6: {}},
        }
        report = bg_profile.report(session)
        self.assertIn("rows by kind: chat 2\n", report)
        self.assertIn("length open", report)
        self.assertIn("waves exact: 1 seen; prediction before them: none measured", report)
        self.assertIn("2 calls  avg 1.750  max 2.0", report)
        self.assertIn("Errors: 2\n  first\n  second", report)
        self.assertNotIn("fractional", report)
        self.assertNotIn("garbage", report)
        self.assertEqual(len(list(bg_profile.rows(session))), 1)
        self.assertIn("Session 1", bg_profile.report({"stages": True, "map": 1, "counts": 1, "rows": 1, "errors": -1}))

    def test_nonfinite_data_uses_standard_json_and_stays_out_of_measurements(self):
        path = self.saved("""HighgroundDB = { bgProfiles = { {
            duration=1e999, invalid={nan, -inf, inf}, infiniteText="ok",
            stages={bad={ms=nan, calls=1, maxMS=1.5}}, rows={ [8]="1.0 end left" }
        } } }""")
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(bg_profile.main([str(path), "--json"]), 0)
        data = json.loads(out.getvalue(), parse_constant=self.fail)[0]
        self.assertEqual(data["invalid"], [None, None, None])
        self.assertIsNone(data["duration"])
        self.assertEqual(data["infiniteText"], "ok")
        self.assertEqual(data["rows"], ["1.0 end left"])
        self.assertNotIn("bad", bg_profile.report(data))

    def test_session_selection_orders_gaps_and_trims_kind_filters(self):
        path = self.saved("""HighgroundDB = { bgProfiles = {
            [42] = {rows={"3.0 chat hi", "4.0 wave last"}},
            [2.0] = {rows={"1.0 wave first", "2.0 me here"}},
        } }""")
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(bg_profile.main([str(path), "--session", "0", "--timeline", "--kinds", "me, wave "]), 0)
        self.assertEqual([line.split()[-1] for line in out.getvalue().splitlines() if line], ["first", "here", "last"])
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(bg_profile.main([str(path), "--session", "2", "--json"]), 0)
        self.assertEqual(json.loads(out.getvalue()), [{"rows": ["3.0 chat hi", "4.0 wave last"]}])

    def test_file_errors_and_malformed_input_give_a_concise_message(self):
        missing = self.saved()
        missing.unlink()
        for path in (missing, self.saved("HighgroundDB = {"), self.saved("HighgroundDB = { [{}] = {} }"),
                     self.saved("HighgroundDB = { bgProfiles = { a=1 b=2 } }"), self.saved("HighgroundDB = dofile()"),
                     self.saved("HighgroundDB = " + "{" * 1000 + "}" * 1000)):
            out, err = io.StringIO(), io.StringIO()
            with contextlib.redirect_stderr(err), contextlib.redirect_stdout(out):
                self.assertEqual(bg_profile.main([str(path), "--json"]), 1)
            self.assertEqual(out.getvalue(), "")
            self.assertIn(f"Cannot read {path}", err.getvalue())
            self.assertNotIn("Traceback", err.getvalue())

    def test_parser_reads_wow_savedvariables(self):
        doc = bg_profile.Parser(SAVED).document()
        other = doc["HighgroundDB"]["other"]
        self.assertEqual(other['quote"d'], "a\\b\ncé")
        self.assertEqual(other["big"], 1e20)
        self.assertEqual(other["neg"], -3)
        self.assertIs(other[7], True)
        self.assertIsNone(doc["HighgroundCharDB"])
        self.assertEqual(doc["HighgroundDB"]["bgProfiles"][0]["errors"], ["12.0 timers: boom"])

    def test_report_measures_resurrection_bases_prediction_and_translation(self):
        session = bg_profile.load_sessions(self.saved())[0]
        text = bg_profile.report(session)
        self.assertIn("your rez 1:00: dead 12.0s at Farm Graveyard; vs game countdown 0.2s, vs Highground's clock -1.0s", text)
        self.assertIn("waves exact: 3 seen; prediction before them: n=3 mean|err|=4.5s max|err|=9.0s within 1.5s=1/3", text)
        self.assertIn("    H Farm: 2 seen; n=2 mean|err|=2.2s max|err|=4.0s within 1.5s=1/2", text)
        self.assertIn("    H (no graveyard): 1 seen; n=1", text)
        self.assertIn("waves shared: 1 seen (1 not used); prediction before them: n=1", text)
        self.assertIn("clock changes H (no graveyard): 1", text)
        self.assertIn("0:40 exact H Farm at=3.0 err=-4.0", text)
        self.assertIn("Stables: A assault at 0:05 captured after 60s (timer said 60.0s), owner A", text)
        self.assertIn("Mine: A assault at 1:06 taken over by H after 9s", text)
        self.assertIn("Farm: A assault at 1:16 defended by H after 10s", text)
        self.assertIn("0:41 predicts A: 1500 - 900", text)
        self.assertIn("no English form", text)
        self.assertIn("1x N Die Schlacht hat begonnen!", text.split("no English form")[1])
        self.assertIn("timers", text)
        self.assertIn("12.0 timers: boom", text)

    def test_cli_timeline_json_and_missing_data(self):
        path = self.saved()
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(bg_profile.main([str(path), "--timeline", "--kinds", "me"]), 0)
        self.assertEqual([line.split()[1] for line in out.getvalue().splitlines() if line], ["me", "me"])
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(bg_profile.main([str(path), "--json"]), 0)
        self.assertIn('"Arathi Basin"', out.getvalue())
        empty = self.saved("HighgroundDB = {\n}\n")
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(bg_profile.main([str(empty)]), 1)

    def test_damaged_rows_are_skipped(self):
        session = {"rows": ["oops", 5, "1.0 chat N ok"], "stages": {"x": "bad"}}
        self.assertEqual(list(bg_profile.rows(session)), [(1.0, "chat", "N ok")])
        self.assertIn("Session 1", bg_profile.report(session))


if __name__ == "__main__":
    unittest.main()
