"""Build the supported Highground distribution with Python's standard library.

A ZIP holds the files an addon's TOCs load (and their XML includes) plus the
globs listed in the TOC field "## X-Package-Files". Paths may go through a link
inside the repository (Highground/libs -> ../../libs/HighgroundKit): the
package gets copies. Each addon builds into OUTPUT_DIR/<Addon>/: the ZIP, SHA256SUMS and
RELEASE_NOTES.md (the first section of its CHANGELOG.md).
"""
import argparse
from contextlib import ExitStack
import hashlib
from pathlib import Path
import re
import shutil
import stat
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET
import zipfile

import addons
import package_assets

SUMMARY_MAX = 200  # CurseForge truncates the project summary past about this length


def release_info(addon):
    """Check the addon is releasable; returns (version, release notes)."""
    metadata = addons.release_metadata(addon)
    version = metadata["version"]
    changelog = (addon.path / "CHANGELOG.md").read_text(encoding="utf-8")
    headings = list(re.finditer(r"^## \[([^\]]+)\].*$", changelog, re.M))
    if not headings or headings[0][1] != version:
        raise ValueError(f"The first {addon.name}/CHANGELOG.md release must be [{version}]")
    # A CurseForge project's description must be refreshed for every release.
    if metadata["curseforge"]:
        description = addon.path / "docs" / "curseforge.md"
        text = description.read_text(encoding="utf-8") if description.exists() else ""
        marker = re.search(rf"<!-- {re.escape(addon.name)} ({addons.VERSION}) -->", text)
        if not marker or marker.group(1) != version:
            raise ValueError(f"docs/curseforge.md must describe {version}: "
                             f"update it and its <!-- {addon.name} {version} --> line")
        summary = re.search(r"## Summary.*?```\n(.*?)\n```", text, re.S)
        if not summary or not 0 < len(summary.group(1)) <= SUMMARY_MAX:
            raise ValueError(f"docs/curseforge.md needs a summary of 1 to {SUMMARY_MAX} characters "
                             "(CurseForge cuts longer ones)")
    end = headings[1].start() if len(headings) > 1 else len(changelog)
    notes = changelog[headings[0].end():end].strip()
    if not notes or not re.search(r"^- \S", notes, re.M):
        raise ValueError("The current changelog needs release notes")
    return version, notes + "\n"


def package_files(addon):
    """Paths (relative to the addon folder) of every file its ZIP holds."""
    files, runtime = set(), set()
    base = addon.path
    repo = base.resolve().parent.parent

    def add(relative, *, loaded=True):
        relative = Path(str(relative).replace("\\", "/"))
        path = base / relative
        if relative.is_absolute() or ".." in relative.parts or not path.resolve().is_relative_to(repo):
            raise ValueError(f"Package path escapes the addon: {relative}")
        if not path.is_file():
            raise ValueError(f"Missing package file: {relative}")
        if relative in (runtime if loaded else files):
            return
        files.add(relative)
        if not loaded:
            return
        runtime.add(relative)
        if path.suffix == ".toc":
            for line in path.read_text(encoding="utf-8-sig").splitlines():
                line = line.strip()
                if line and not line.startswith("#"):
                    add(relative.parent / line.replace("\\", "/"))
        elif path.suffix == ".xml":
            for node in ET.parse(path).iter():
                if node.tag.rsplit("}", 1)[-1] in {"Script", "Include"} and "file" in node.attrib:
                    add(relative.parent / node.attrib["file"].replace("\\", "/"))

    for toc in addons.tocs(base):
        add(toc.name)
    # WoW reads the addon-list icon directly from TOC metadata.
    icon = addons.field(base, "IconTexture")
    if icon:
        prefix = f"Interface/AddOns/{addon.name}/"
        icon = icon.replace("\\", "/")
        if not icon.startswith(prefix):
            raise ValueError(f"{addon.name}: IconTexture must belong to its addon folder")
        add(icon[len(prefix):], loaded=False)
    for pattern in (addons.field(base, "X-Package-Files") or "").split():
        matches = sorted(p for p in base.glob(pattern) if p.is_file())
        if not matches:
            raise ValueError(f"{addon.name}: nothing matches X-Package-Files {pattern}")
        for path in matches:
            # Bindings.xml loads without a TOC entry. Visit its includes
            # even if a different package glob already picked them up.
            add(path.relative_to(base), loaded=path == base / "Bindings.xml")
    package_assets.validate(addon, files, runtime)
    return sorted(files)


def checksum(archive):
    """The single SHA256SUMS line used at build and publication."""
    digest = hashlib.sha256()
    with archive.open("rb") as stream:
        while chunk := stream.read(256 * 1024):
            digest.update(chunk)
    return f"{digest.hexdigest()}  {archive.name}\n"


def install_outputs(output, files):
    """Replace completed files on the same filesystem, rolling back a failed replacement."""
    with ExitStack() as rollback:
        for staged in files:
            dest = output / staged.name
            if dest.exists() or dest.is_symlink():
                if not dest.is_file():
                    raise ValueError(f"Expected a file at {dest}")
                previous = staged.with_name(f"previous-{staged.name}")
                shutil.copy2(dest, previous, follow_symlinks=False)
                staged.replace(dest)
                rollback.callback(previous.replace, dest)
            else:
                staged.replace(dest)
                rollback.callback(dest.unlink, missing_ok=True)
        rollback.pop_all()


def build(addon, output):
    """Write the ZIP, SHA256SUMS and RELEASE_NOTES.md into output; returns (version, ZIP path)."""
    version, notes = release_info(addon)
    files = package_sources(addon)
    output.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=output, prefix=".build-") as directory:
        stage = Path(directory)
        archive = stage / addon.zip_name(version)
        with zipfile.ZipFile(archive, "w") as package:
            for relative, source in sorted(files.items()):
                # Fixed timestamps, order and modes make repeated builds reproducible.
                info = zipfile.ZipInfo(relative, (1980, 1, 1, 0, 0, 0))
                info.create_system = 3
                info.external_attr = 0o100644 << 16
                package.writestr(info, source.read_bytes(),
                                 compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
        sums = stage / "SHA256SUMS"
        release = stage / "RELEASE_NOTES.md"
        release.write_text(notes, encoding="utf-8")
        sums.write_text(checksum(archive), encoding="utf-8")
        install_outputs(output, (archive, release, sums))
    return version, output / archive.name


def package_sources(addon):
    """Archive paths mapped to source files, including explicit internal dependencies."""
    packages = [addon]
    versions = set(addon.game_versions)
    dependencies = set((addons.field(addon.path, "Dependencies") or "").replace(",", " ").split())
    bundled = (addons.field(addon.path, "X-Bundled-Addons") or "").split()
    if len(set(bundled)) != len(bundled):
        raise ValueError(f"{addon.name}: duplicate X-Bundled-Addons entry")
    for name in bundled:
        if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_]*", name):
            raise ValueError(f"Invalid bundled addon dependency: {name}")
        path = addon.path.parent / name
        if not path.is_dir() or not addons.tocs(path) or not addons.flag(path, "X-Internal"):
            raise ValueError(f"Missing internal bundled addon: {name}")
        module = addons.field(path, "X-Highground-Module")
        # Load-on-demand addons (such as languages) load when Highground asks for them.
        load_mode = addons.field(path, "LoadOnDemand")
        if load_mode not in (None, "0", "1") or (module and load_mode == "1"):
            raise ValueError(f"{name}: invalid LoadOnDemand for bundled addon")
        on_demand = load_mode == "1"
        if addons.field(path, "X-Highground-Locale") and (module or not on_demand):
            raise ValueError(f"Invalid optional bundled language: {name}")
        if module or on_demand:
            if addon.name != "Highground" or addons.field(path, "Dependencies") != addon.name or name in dependencies:
                raise ValueError(f"Invalid optional bundled {'module' if module else 'load-on-demand addon'}: {name}")
        elif name not in dependencies:
            raise ValueError(f"Invalid bundled addon dependency: {name}")
        if addons.field(path, "X-Bundled-Addons"):
            raise ValueError("Nested bundled addons are not supported")
        package = addons.Addon(name, path)
        missing = versions.difference(package.game_versions)
        if name in dependencies and missing:
            raise ValueError(f"{name}: required dependency lacks Interface support for {', '.join(sorted(missing))}")
        packages.append(package)
    if addon.name == "Highground" and (missing := dependencies.difference(bundled)):
        raise ValueError(f"Missing required bundled addons: {', '.join(sorted(missing))}")
    return {f"{package.name}/{relative.as_posix()}": package.path / relative
            for package in packages for relative in package_files(package)}


def validate_archive(addon, archive):
    """Reject substituted or edited artifacts, even with a recomputed checksum."""
    archive = Path(archive)
    if archive.name != addon.zip_name():
        raise ValueError(f"Expected addon archive {addon.zip_name()}, got {archive.name}")
    expected = package_sources(addon)
    try:
        with zipfile.ZipFile(archive) as package:
            names = package.namelist()
            if len(names) != len(set(names)) or set(names) != set(expected):
                raise ValueError("Addon archive contains unexpected, duplicate or missing files")
            for entry in package.infolist():
                source = expected[entry.filename]
                if stat.S_ISLNK(entry.external_attr >> 16) or entry.file_size != source.stat().st_size:
                    raise ValueError(f"Addon archive does not match its source: {entry.filename}")
                if package.read(entry) != source.read_bytes():
                    raise ValueError(f"Addon archive does not match its source: {entry.filename}")
    except zipfile.BadZipFile as error:
        raise ValueError("Invalid addon ZIP archive") from error


def main():
    found = addons.load()
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("names", nargs="*", metavar="ADDON",
                        help=f"addons to build (default: all of {', '.join(found)})")
    parser.add_argument("--output-dir", type=Path, default=addons.ROOT / "dist",
                        help="each addon builds into OUTPUT_DIR/<Addon>/")
    parser.add_argument("--github-output", type=Path,
                        help="with one ADDON: append its version, tag and artifact name to this file")
    args = parser.parse_args()
    unknown = [name for name in args.names if name not in found]
    if unknown:
        parser.error(f"unsupported addon: {', '.join(unknown)}; standalone addons are deprecated, use Highground")
    if args.github_output and len(args.names) != 1:
        parser.error("--github-output needs exactly one ADDON")
    for name in args.names or found:
        addon = found[name]
        version, archive = build(addon, addon.dist(args.output_dir))
        print(f"Built {archive} ({archive.stat().st_size:,} bytes)")
    if args.github_output:
        with args.github_output.open("a", encoding="utf-8") as output:
            output.write(f"version={version}\ntag={addon.tag(version)}\nartifact={addon.artifact(version)}\n")


if __name__ == "__main__":
    main()
