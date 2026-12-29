"""Validate Highground: the repository's generic checks (tools/lint) plus manifest order and theme colours.

The generic checks cover duplicate TOC entries, XML references, unloaded
modules, accidental globals, the 400-line limit and Lua 5.1 compilation.
"""
from pathlib import Path
import re
import sys

root = Path(__file__).resolve().parent.parent
sys.dont_write_bytecode = True  # no __pycache__ in tools/lint
lint_path = str(root.parent.parent / "tools" / "lint")
if lint_path not in sys.path:
    sys.path.insert(0, lint_path)
import lint  # noqa: E402

BG = "features/battlegrounds"
# Intentional global writes: SavedVariables, slash commands, key bindings, and
# names that XML or bindings reference. Anything else is an accidental global.
allowed_globals = {
    "HighgroundWindowCoordinator", "HighgroundLocale",
    "HighgroundDB", "HighgroundCharDB", "HighgroundBountyNetworkDB", "HighgroundReputationNetworkDB", "HighgroundMatchArchiveDB",
    "BINDING_HEADER_HIGHGROUND",
    "Highground_Call", "Highground_TeamHealer", "Highground_TeamIcon", "Highground_Hub", "Highground_BountyBoard", "Highground_WorldMark", "HighgroundPinMixin",
    "KillOrderTargetButton", "KillOrderMarkButton", "KillOrderFocusButton",
}
allowed_global_prefixes = ("SLASH_HIGHGROUND", "BINDING_NAME_HIGHGROUND_", "BINDING_NAME_CLICK Highground")


def runtime_files(folder):
    """Check both client manifests and return their combined Lua files."""
    # Walk the feature folders and follow the one link to the shared library.
    files = (p for base in (folder, folder / "libs") for p in base.rglob("*") if p.suffix in {".lua", ".xml"})
    runtime = {p.relative_to(folder).as_posix() for p in files if "tests" not in p.relative_to(folder).parts and p.is_file()}
    # Non-English catalogs have their own load-on-demand manifests.
    runtime -= {name for name in runtime if name != "libs/locale/enUS.lua"
                and re.fullmatch(r"libs/locale/[a-z]{2}[A-Z]{2}\.lua", name)}
    lua_files = set()
    # Forever shares the Retail manifest. Check the full load set including XML
    # so another client's configuration cannot slip in through an include.
    tocs = {"Highground.toc": ("retail", "forever"), "Highground_Cata.toc": ("cata",)}
    for toc, clients in tocs.items():
        entries = lint.toc_entries(folder, toc)
        excluded = tuple(prefix for other in ("retail", "forever", "cata") if other not in clients
                         for prefix in (f"{BG}/config/{other}/", f"compat/{other}/"))
        expected = {name for name in runtime if not name.startswith(excluded)}
        loaded = lint.loaded_files(folder, [*entries, "Bindings.xml"])  # WoW loads bindings automatically.
        assert expected <= loaded, f"Unloaded modules in {toc}: {sorted(expected - loaded)}"
        assert loaded <= expected, f"Unexpected modules in {toc}: {sorted(loaded - expected)}"
        for client in clients:
            assert f"{BG}/config/{client}/Classes.lua" in entries, f"Missing {client} class data in {toc}"
        assert entries.index(f"{BG}/rules/Combat.lua") < entries.index(f"{BG}/core/State.lua")
        assert entries.index("config/Focus.lua") < entries.index(f"{BG}/core/State.lua") < entries.index("ui/Focus.lua")
        assert not any(s.startswith("libs/standalone/") for s in entries), "Highground is not a standalone addon"
        lua_files.update(name for name in loaded if name.endswith(".lua"))
    return lua_files


# Colours are theme tokens (config/Theme.lua, config/themes/): no numeric
# colours or |cff codes elsewhere. Class colours come from the game at
# runtime, so they never appear as literals.
num = r"-?(?:\d+\.?\d*|\.\d+)"
three = rf"{num}\s*,\s*{num}\s*,\s*{num}"
colour_literals = [
    re.compile(rf"(?:Set(?:Text|Vertex|StatusBar|Backdrop|BackdropBorder|Shadow)Color|SetColorTexture|SetGradient"
               rf"|AddLine|AddDoubleLine|Core\.Fill|Core\.Border)\s*\([^)]*?\b{three}"),
    re.compile(rf"\{{\s*{three}\s*(?:,\s*{num}\s*)?\}}"),
    re.compile(rf"\b[rgb]\s*=\s*{num}\s*,\s*[rgb]\s*=\s*{num}"),
    re.compile(r"\|c[fF]{2}[0-9a-fA-F]{6}"),
]
# Number lists that are not colours: (file, text on the line).
colour_allowed = {
    ("libs/bounty/Alerts.lua", "ICON_CROP"),
    ("libs/bounty/Currency.lua", "local GOLD_PRESETS ="),
    ("features/battlegrounds/timers/ScoreWidgets.lua", "local BAR_WIDGETS ="),
}
theme_files = {"libs/config/Theme.lua"} | {p.relative_to(root).as_posix() for p in (root / "libs/config/themes").glob("*.lua")}


def check_colours(runtime_lua):
    literals = []
    for name in sorted(runtime_lua - theme_files):
        if name.startswith(tuple(f"{BG}/config/{d}/" for d in ("battlegrounds", "cata", "retail", "forever"))):
            continue  # map coordinates and spell lists
        for number, line in enumerate((root / name).read_text().splitlines(), 1):
            code = line.split("--", 1)[0]
            if any(p.search(code) for p in colour_literals) and not any(
                    f == name and text in line for f, text in colour_allowed):
                literals.append(f"{name}:{number}: {line.strip()}")
    assert not literals, "Colour literals outside the theme files (use a theme token):\n  " + "\n  ".join(literals)


if __name__ == "__main__":
    runtime_lua = runtime_files(root)
    lua_count = lint.validate_runtime(root, runtime_lua, allowed_globals, allowed_global_prefixes)
    check_colours(runtime_lua)
    lua_count += lint.check_sources(root.parent.parent / "tools")
    lua_count += lint.check_sources(root.parent.parent / "libs" / "HighgroundKit")
    print(f"Manifests, XML, 400-line limit, and {lua_count} Lua files validated")
