"""Read the same addon-local TOC and XML load order for lint and packaging."""
from pathlib import Path
import xml.etree.ElementTree as ET


def local_path(value):
    """Normalize separators and dot aliases before joining a containing folder."""
    name = Path(str(value).strip().replace("\\", "/"))
    if not name.parts or name.is_absolute() or ":" in str(name) or ".." in name.parts:
        raise ValueError(f"Package path escapes the addon or is empty: {value}")
    return name


def toc_entries(toc):
    """Direct loads in order, ignoring the byte order mark, metadata and comments."""
    entries = []
    for line in Path(toc).read_text(encoding="utf-8-sig").splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            entries.append(local_path(line))
    if len(set(entries)) != len(entries):
        raise ValueError(f"Duplicate load entry in {toc}")
    return entries


def _includes(path, name):
    try:
        tree = ET.parse(path)
    except ET.ParseError as exc:
        raise ValueError(f"Invalid XML in {name}: {exc}") from exc
    for node in tree.iter():
        kind = node.tag.rsplit("}", 1)[-1]
        if kind not in {"Script", "Include"} or kind == "Script" and "file" not in node.attrib:
            continue  # Inline handlers and widget textures are not file dependencies.
        relative = local_path(node.get("file", ""))
        if relative.suffix != (".lua" if kind == "Script" else ".xml"):
            raise ValueError(f"Invalid {kind} dependency in {name}: {relative}")
        yield name.parent / relative


def load_order(root, entries, check=None):
    """Walk one client's manifest depth first. Do not lose repeats in a set union."""
    root = Path(root)
    pending = [(local_path(name), "TOC") for name in entries]
    pending.reverse()
    sources = {}
    while pending:
        name, source = pending.pop()
        if name in sources:
            raise ValueError(f"Duplicate or cyclic load of {name} via {source} (first via {sources[name]})")
        sources[name] = source
        if name.suffix not in {".lua", ".xml"}:
            raise ValueError(f"Unsupported manifest entry in {source}: {name}")
        if check is not None:
            check(name)
        elif not (root / name).is_file():
            raise ValueError(f"Missing runtime file: {name}")
        if name.suffix == ".xml":
            pending.extend((child, name) for child in reversed(list(_includes(root / name, name))))
    return list(sources)
