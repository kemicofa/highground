"""Report on battleground recordings made with /hg bg profiler.

Reads HighgroundDB.bgProfiles from WoW's SavedVariables file (written on
/reload or logout):

    python3 scripts/bg_profile.py "<WoW>/WTF/Account/<account>/SavedVariables/Highground.lua"
    python3 scripts/bg_profile.py FILE --session 2 --timeline --kinds wave,me,gy
    python3 scripts/bg_profile.py FILE --json > profile.json

Rows are "<seconds since start> <kind> <text>"; the kinds are described in
addons/Highground/docs/saved-data.md.
"""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
import json
import math
import os
from pathlib import Path
import re
import statistics
import sys

# Keep Parser available here for existing scripts that import it.
if __package__:
    from .saved_variables import Parser, array, load
else:
    if sys.flags.isolated:
        sys.path.insert(0, str(Path(__file__).resolve().parent))
    from saved_variables import Parser, array, load


def load_sessions(path: Path) -> list[dict]:
    saved = load(path, "HighgroundDB", "bgProfiles")
    db = saved.get("HighgroundDB")
    sessions = db.get("bgProfiles") if isinstance(db, dict) else None
    kept = []
    for session in array(sessions):
        if not isinstance(session, dict):
            continue
        for key in ("rows", "errors"):
            if key in session:
                session[key] = array(session[key])
        kept.append(session)
    return kept


ROW = re.compile(r"^(-?\d+(?:\.\d+)?) (\S+) ?(.*)$")
FIELD = re.compile(r"(\w+)=(\S+)")


def rows(session: dict):
    for row in array(session.get("rows")):
        match = ROW.match(row) if isinstance(row, str) else None
        if match and (time := number(match.group(1))) is not None and time >= 0:
            yield time, match.group(2), match.group(3)


def fields(text: str) -> dict:
    """key=value pairs; a trailing gy= keeps its spaces (graveyard names)."""
    out = dict(FIELD.findall(text))
    if " gy=" in text:
        out["gy"] = text.rsplit(" gy=", 1)[1]
    return out


def number(value):
    try:
        n = float(value)
        return n if not isinstance(value, bool) and math.isfinite(n) else None
    except (TypeError, ValueError, OverflowError):
        return None


def counter(value):
    n = number(value)
    return int(n) if n is not None and n >= 0 and n.is_integer() else None


def mapping(value) -> dict:
    return value if isinstance(value, dict) else {}


def clock(seconds: float) -> str:
    return f"{int(seconds // 60)}:{int(seconds % 60):02d}"


def errors_line(values: list[float]) -> str:
    if not values:
        return "none measured"
    absolute = [abs(v) for v in values]
    return (f"n={len(values)} mean|err|={statistics.mean(absolute):.1f}s max|err|={max(absolute):.1f}s "
            f"within 1.5s={sum(a <= 1.5 for a in absolute)}/{len(values)}")


WAVE = re.compile(r"^(\S+) (\S) (.*?) ?at=")


def resurrection(session: dict) -> list[str]:
    out, by_conf, by_gy, misses = [], defaultdict(list), defaultdict(list), []
    rez, jumps, clocks, advice, unused = [], Counter(), [], 0, Counter()
    for t, kind, text in rows(session):
        f = fields(text)
        if kind == "wave":
            match = WAVE.match(text)
            conf = match.group(1) if match else text.split(" ", 1)[0]
            err = number(f.get("err"))
            by_conf[conf].append(err)
            # Not used: a late teammate report or a lower-ranked source.
            if f.get("kept") == "false":
                unused[conf] += 1
            if match:
                by_gy[conf, f"{match.group(2)} {match.group(3) or '(no graveyard)'}"].append(err)
            if err is not None and abs(err) > 1.5:
                misses.append(f"  {clock(t)} {text}")
        elif kind == "me" and text.startswith("rez "):
            rez.append((t, f))
        elif kind == "gy":
            gy = text.split(" next=")[0].rstrip()
            jumps[gy if " " in gy else f"{gy} (no graveyard)"] += 1
        elif kind == "clock":
            clocks.append(f"  {clock(t)} {text}")
        elif kind == "advice":
            advice += 1
    out.append("Resurrection")
    for t, f in rez:
        out.append(f"  your rez {clock(t)}: dead {f.get('after')}s at {f.get('gy', '-')}; "
                   f"vs game countdown {f.get('healerErr')}s, vs Highground's clock {f.get('gyErr')}s")
    gy_errors = [e for e in (number(f.get("gyErr")) for _, f in rez) if e is not None]
    out.append(f"  your rez vs Highground's clock: {errors_line(gy_errors)}")
    for conf, values in sorted(by_conf.items()):
        measured = [v for v in values if v is not None]
        note = f" ({unused[conf]} not used)" if unused[conf] else ""
        out.append(f"  waves {conf}: {len(values)} seen{note}; prediction before them: {errors_line(measured)}")
        # Per graveyard: one clock mixing several graveyards shows up here.
        for (gy_conf, name), gy_values in sorted(by_gy.items()):
            if gy_conf == conf:
                gy_measured = [v for v in gy_values if v is not None]
                out.append(f"    {name}: {len(gy_values)} seen; {errors_line(gy_measured)}")
    if misses:
        out.append("  predictions off by more than 1.5s:")
        out.extend(misses[:12])
    for name, count in jumps.most_common():
        out.append(f"  clock changes {name}: {count}")
    out.extend(clocks[:12])
    out.append(f"  'die now' advice given: {advice}")
    return out


def bases(session: dict) -> list[str]:
    out, assault_at, captures = ["Bases"], {}, []
    for t, kind, text in rows(session):
        if kind != "node":
            continue
        name = text.split(" owner=")[0]
        f = fields(text)
        owner, assault = f.get("owner", "-"), f.get("assault", "-")
        if name in assault_at and assault != assault_at[name][2]:
            started, predicted, team, before = assault_at.pop(name)
            head = f"  {name}: {team} assault at {clock(started)}"
            if assault != "-":
                captures.append(f"{head} taken over by {assault} after {t - started:.0f}s")
            elif owner == before and owner != "-":
                captures.append(f"{head} defended by {owner} after {t - started:.0f}s")
            else:
                captures.append(f"{head} captured after {t - started:.0f}s "
                                f"(timer said {predicted if predicted is not None else '-'}s), owner {owner}")
        if assault != "-" and name not in assault_at:
            assault_at[name] = (t, number(f.get("capLeft")), assault, owner)
    out.extend(captures or ["  no assaults seen"])
    return out


def prediction(session: dict) -> list[str]:
    out, last = ["Score prediction (objective window WIN row)"], None
    for t, kind, text in rows(session):
        if kind == "obj":
            for part in text.split(" | "):
                bits = part.split(":")
                if bits[0] == "WIN" and len(bits) >= 4 and bits[1] != last:
                    last = bits[1]
                    out.append(f"  {clock(t)} predicts {bits[1]}: {':'.join(bits[2:-1])}")
        elif kind == "match" and text.startswith("complete"):
            out.append(f"  {clock(t)} match {text}")
    return out if len(out) > 1 else out + ["  no prediction shown"]


def chat(session: dict) -> list[str]:
    english = str(session.get("locale") or "enUS").startswith("en")
    templates, untranslated = Counter(), Counter()
    for _, kind, text in rows(session):
        if kind != "chat":
            continue
        shape = re.sub(r"\d+", "#", text)
        templates[shape] += 1
        channel = text.split(" ", 1)[0]
        if not english and channel in ("A", "H", "N") and " => " not in text:
            untranslated[shape] += 1
    out = ["Chat (numbers as #)"]
    out.extend(f"  {count:3d}x {shape}" for shape, count in templates.most_common(25))
    if untranslated:
        out.append("  battleground lines with no English form (translation tables missed them):")
        out.extend(f"  {count:3d}x {shape}" for shape, count in untranslated.most_common(25))
    return out


def world(session: dict) -> list[str]:
    widgets, pois, vignettes, comms, flags = {}, {}, Counter(), [], Counter()
    for t, kind, text in rows(session):
        if kind == "widget":
            widgets[text.split(" ", 1)[0]] = text
        elif kind == "poi" and not text.endswith(" gone"):
            pois[text.split(" at=")[0]] = True
        elif kind == "vignette":
            vignettes[text[2:]] += 1
        elif kind == "comms":
            comms.append(f"  {clock(t)} {text}")
        elif kind == "flag":
            flags[text.split("=")[0]] += 1
    out = ["World state"]
    out.extend(f"  widget {text}" for text in widgets.values())
    out.extend(f"  poi {key}" for key in pois)
    out.extend(f"  vignette {key} ({count} changes)" for key, count in vignettes.items())
    out.extend(f"  flag changes {key}: {count}" for key, count in flags.items())
    out.extend(comms)
    return out


def performance(session: dict) -> list[str]:
    stages = mapping(session.get("stages"))
    out = ["Highground stage time (guarded callbacks)"]
    ranked = []
    for name, row in stages.items():
        if not isinstance(name, str) or not isinstance(row, dict):
            continue
        calls = counter(row.get("calls"))
        ms, peak = number(row.get("ms")), number(row.get("maxMS"))
        if calls is not None and ms is not None and ms >= 0 and peak is not None and peak >= 0:
            ranked.append((name, calls, ms, peak))
    for name, calls, ms, peak in sorted(ranked, key=lambda item: -item[2])[:12]:
        out.append(f"  {name:40.40s} {ms:9.1f} ms  {calls:7d} calls  avg {ms / max(calls, 1):.3f}  max {peak:.1f}")
    errors = [e for e in array(session.get("errors")) if isinstance(e, str)]
    out.append(f"Errors: {len(errors)}")
    out.extend(f"  {e}" for e in errors)
    return out


def header(session: dict, number_: int) -> list[str]:
    m = mapping(session.get("map"))
    counts = mapping(session.get("counts"))
    duration = number(session.get("duration"))
    length = clock(duration) if duration is not None and duration >= 0 else "open"
    entries = [(k, v) for k, count in counts.items() if isinstance(k, str) and (v := counter(count)) is not None]
    kinds = ", ".join(f"{k} {v}" for k, v in sorted(entries, key=lambda kv: -kv[1]))
    return [f"Session {number_}: {m.get('name', '?')} ({m.get('id', '?')}, {m.get('kind', '?')}, {m.get('mode', '?')}) "
            f"{session.get('date', '?')}",
            f"  {session.get('game')}/{session.get('client')} {session.get('locale')} build {session.get('build')} "
            f"Highground {session.get('addon')}",
            f"  length {length}, stopped: {session.get('stop', 'still open')}, "
            f"rows {len(array(session.get('rows')))}, dropped {counter(session.get('dropped')) or 0}",
            f"  rows by kind: {kinds}"]


def report(session: dict, number_: int = 1) -> str:
    sections = [header(session, number_), resurrection(session), bases(session), prediction(session),
                chat(session), world(session), performance(session)]
    return "\n\n".join("\n".join(section) for section in sections)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("path", nargs="?", default=os.environ.get("HIGHGROUND_SAVED"),
                        help="SavedVariables/Highground.lua (default: $HIGHGROUND_SAVED)")
    parser.add_argument("--session", type=int, default=1, help="1 = newest (default), 0 = all")
    parser.add_argument("--timeline", action="store_true", help="print the rows instead of the report")
    parser.add_argument("--kinds", help="with --timeline: comma-separated kinds to keep")
    parser.add_argument("--json", action="store_true", help="print the sessions as JSON")
    args = parser.parse_args(argv)
    if not args.path:
        parser.error("give the SavedVariables file or set HIGHGROUND_SAVED")
    try:
        sessions = load_sessions(Path(args.path))
    except (OSError, ValueError) as exc:
        detail = exc.strerror if isinstance(exc, OSError) else str(exc)
        print(f"Cannot read {args.path}: {detail}", file=sys.stderr)
        return 1
    if not sessions:
        print("No battleground recordings. Record one with /hg bg profiler start, then /reload.", file=sys.stderr)
        return 1
    if args.session < 0 or args.session > len(sessions):
        parser.error(f"--session must be 0..{len(sessions)}")
    chosen = list(enumerate(sessions, 1)) if args.session == 0 else [(args.session, sessions[args.session - 1])]
    if args.json:
        print(json.dumps([s for _, s in chosen], indent=1, ensure_ascii=False, allow_nan=False))
        return 0
    kinds = {kind.strip() for kind in (args.kinds or "").split(",") if kind.strip()}
    for index, session in chosen:
        if args.timeline:
            for t, kind, text in rows(session):
                if not kinds or kind in kinds:
                    print(f"{clock(t):>6} {kind:8s} {text}")
        else:
            print(report(session, index))
        print()
    return 0


if __name__ == "__main__":
    sys.exit(main())
