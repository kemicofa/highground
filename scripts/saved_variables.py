"""Read the table subset WoW writes to SavedVariables without running Lua."""
from __future__ import annotations

import math
from pathlib import Path
import re

TOKEN = re.compile(r"""
    (?P<space>\s+|--[^\n]*)
  | (?P<string>"(?:\\.|\\\n|[^"\\])*")
  | (?P<number>-?(?:0[xX][0-9a-fA-F]+|(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?|(?:inf|nan)\b))
  | (?P<name>[A-Za-z_][A-Za-z0-9_]*)
  | (?P<symbol>[{}\[\]=,;])
""", re.VERBOSE)
ESCAPES = {b"n": b"\n", b"t": b"\t", b"r": b"\r", b"a": b"\a", b"b": b"\b", b"f": b"\f", b"v": b"\v"}
ESCAPE = re.compile(rb"\\([0-9]{1,3}|.)", re.DOTALL)


def unquote(literal: str) -> str:
    def replace(match):
        char = match[1]
        if char.isdigit():
            value = int(char)
            if value > 255:
                raise ValueError("invalid decimal byte escape")
            return bytes([value])
        return ESCAPES.get(char, char)

    data = literal[1:-1].encode("utf-8", "surrogateescape")
    return ESCAPE.sub(replace, data).decode("utf-8", "replace")


def tokens(text: str):
    pos = 0
    while pos < len(text):
        match = TOKEN.match(text, pos)
        if not match:
            raise ValueError(f"unrecognized input at character {pos}")
        if match.lastgroup != "space":
            yield match.lastgroup, match.group(), pos
        pos = match.end()


class Parser:
    """One token of lookahead, even when a file contains years of history."""

    def __init__(self, text: str):
        self.tokens = tokens(text)
        self.end = ("end", "", len(text))
        self.current = next(self.tokens, self.end)
        self.ahead = next(self.tokens, self.end)

    def take(self, expected=None):
        kind, text, pos = self.current
        if kind == "end" or expected is not None and text != expected:
            what = repr(expected) if expected is not None else "a value"
            raise ValueError(f"expected {what} at character {pos}")
        self.current, self.ahead = self.ahead, next(self.tokens, self.end)
        return kind, text

    def document(self, only=()) -> dict:
        """Optionally retain only a path such as ('HighgroundDB', 'bgProfiles')."""
        out = {}
        while self.current[0] != "end":
            if self.current[0] != "name":
                raise ValueError(f"expected a saved variable at character {self.current[2]}")
            _, name = self.take()
            self.take("=")
            if not only or name == only[0]:
                out[name] = self.value(only[1:])
            else:
                self.value(None)
            if self.current[1] == ";":
                self.take()
        return out

    def value(self, only=()):
        pos = self.current[2]
        kind, text = self.take()
        if text == "{":
            return self.table(only)
        if kind == "string":
            return unquote(text) if only is not None else None
        if kind == "number":
            if only is None:
                return None
            if "x" in text or "X" in text:
                return int(text, 16)
            if not re.search(r"[.eEni]", text):
                return int(text)
            n = float(text)
            return n if math.isfinite(n) else None
        if text in ("true", "false"):
            return text == "true"
        if text == "nil":
            return None
        raise ValueError(f"expected a saved value at character {pos}")

    def table(self, only):
        # None discards the subtree, () keeps it all. In both cases consume
        # the same grammar so an incomplete saved file cannot look complete.
        fields, index = {}, 1
        while self.current[1] != "}":
            if self.current[1] == "[":
                self.take()
                pos = self.current[2]
                key = self.value()
                if not isinstance(key, (int, float, str)):
                    raise ValueError(f"invalid table key at character {pos}")
                if isinstance(key, float) and key.is_integer():
                    key = int(key)
                self.take("]")
                self.take("=")
            elif self.current[0] == "name" and self.ahead[1] == "=":
                key = self.take()[1]
                self.take("=")
            else:
                key = index
                index += 1
            if only is None or only and key != only[0]:
                self.value(None)
            else:
                fields[key] = self.value(only[1:])
            if self.current[1] in (",", ";"):
                self.take()
            elif self.current[1] != "}":
                raise ValueError(f"expected a separator or closing brace at character {self.current[2]}")
        self.take("}")
        if only is None:
            return None
        if all(type(k) is int and 1 <= k <= len(fields) for k in fields):
            return [fields[k] for k in range(1, len(fields) + 1)]
        return fields


def load(path: Path, *keys: str) -> dict:
    text = path.read_text(encoding="utf-8-sig", errors="surrogateescape")
    try:
        return Parser(text).document(keys)
    except RecursionError as exc:
        raise ValueError("saved tables nested too deeply") from exc


def array(value) -> list:
    """Read positive integer indices in order. Never walk the missing keys."""
    if isinstance(value, list):
        return value
    if isinstance(value, dict):
        return [value[k] for k in sorted(k for k in value if type(k) is int and k > 0)]
    return []
