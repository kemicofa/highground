"""The repository's addons and their release facts, read from their TOC files.

Each folder in addons/ with a TOC file is an addon. Its TOCs give the title
("## Title"), version ("## Version"), game versions ("## Interface"), CurseForge
project ("## X-Curse-Project-ID"), Wago project ("## X-Wago-ID"), release type
("## X-Release-Type": release, beta or alpha, or a numbered beta.1 or alpha.1;
release when absent) and extra package files ("## X-Package-Files").

Highground is the only supported distribution. Internal dependencies and
deprecated standalone hosts are excluded from release discovery.

Where a supported version goes:
- a GitHub release: tagged <Folder>-vX.Y.Z, or vX.Y.Z for
  the addon with "## X-GitHub-Latest: true" (Highground), which is also the
  repository's "Latest" release (a beta or alpha is a prerelease instead);
- a CurseForge project: an upload through the CurseForge API, recorded by the
  tag curseforge-<its tag>;
- a Wago project: an upload to Wago, recorded by the tag wago-<its tag>.

  python3 scripts/addons.py   # prints the manifest as JSON
"""
from dataclasses import dataclass
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parent.parent
VERSION = r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)"  # major.minor.patch
STAGE = r"(alpha|beta)(?:\.([1-9][0-9]*))?"  # a prerelease, optionally numbered: beta, beta.1


def tocs(path):
    """The addon's TOC files, by name."""
    return sorted(Path(path).glob("*.toc"))


def toc_field(toc, name):
    """Every value of the "## Name: value" field in one TOC file."""
    text = Path(toc).read_text(encoding="utf-8-sig")
    # \s includes newlines. A blank directive must never read the following line.
    return re.findall(rf"^[ \t]*##[ \t]*{re.escape(name)}[ \t]*:[ \t]*(.*?)[ \t]*$", text, re.M | re.I)


def _value(toc, name):
    values = toc_field(toc, name)
    if not values:
        return None
    if len(values) != 1 or not values[0]:
        raise ValueError(f"{toc.name}: expected one nonempty {name} declaration")
    return values[0]


def field(path, name):
    """A TOC field that has the same value in every TOC of the addon, or None when absent."""
    values = {_value(toc, name) for toc in tocs(path)}
    if len(values) != 1:
        raise ValueError(f"{Path(path).name}: every TOC needs the same {name}")
    return values.pop()


def flag(path, name):
    """Optional publishing flags default to false only when omitted."""
    value = field(path, name)
    if value is not None and value.lower() not in ("true", "false"):
        raise ValueError(f"{Path(path).name}: {name} must be true or false")
    return value is not None and value.lower() == "true"


def game_versions(path):
    """Game versions from the TOCs' "## Interface" lines: 120105 -> "12.1.5", 40402 -> "4.4.2"."""
    names = []
    for toc in tocs(path):
        numbers = (_value(toc, "Interface") or "").split(",")
        for number in numbers:
            if not re.fullmatch(r"[1-9][0-9]{4,}", number.strip()):
                raise ValueError(f"{toc.name}: expected comma-separated Interface numbers")
            n = int(number)
            name = f"{n // 10000}.{n // 100 % 100}.{n % 100}"
            if name not in names:
                names.append(name)
    return names


def version(path):
    """The addon's major.minor.patch version; every TOC must hold the same one."""
    versions = set()
    for toc in tocs(path):
        found = toc_field(toc, "Version")
        if len(found) != 1 or not re.fullmatch(VERSION, found[0]):
            raise ValueError(f"{toc.name} must contain one major.minor.patch version")
        versions.add(found[0])
    if len(versions) != 1:
        raise ValueError(f"{Path(path).name}: client TOC versions must match")
    return versions.pop()


@dataclass(frozen=True)
class Addon:
    """One addon folder. TOC facts are read when asked for, so edits show at once."""

    name: str  # folder name, also the ZIP's top folder
    path: Path

    @property
    def title(self):
        return field(self.path, "Title") or self.name

    @property
    def version(self):
        return version(self.path)

    @property
    def project(self):
        """CurseForge project ID, or None."""
        return field(self.path, "X-Curse-Project-ID")

    @property
    def wago(self):
        """Wago Addons project ID, or None."""
        return field(self.path, "X-Wago-ID")

    @property
    def latest(self):
        """The repository's main addon ("## X-GitHub-Latest: true"): tag vX.Y.Z, the "Latest" release."""
        return flag(self.path, "X-GitHub-Latest")

    @property
    def release_stage(self):
        """The TOCs' "## X-Release-Type": release, beta or alpha, or a numbered beta
        or alpha (beta.1) that follows the plain one of the same version."""
        stage = (field(self.path, "X-Release-Type") or "release").lower()
        if stage != "release" and not re.fullmatch(STAGE, stage):
            raise ValueError(f"{self.name}: X-Release-Type must be release, beta, alpha, beta.N or alpha.N")
        return stage

    @property
    def release_type(self):
        """release, beta or alpha, without a number; CurseForge and Wago label the upload with it."""
        return self.release_stage.split(".")[0]

    @property
    def prerelease(self):
        """A beta or alpha: a GitHub prerelease, never the "Latest" release."""
        return self.release_type != "release"

    @property
    def deprecated(self):
        """Deprecated metadata is rejected by publication commands."""
        return flag(self.path, "X-Deprecated")

    @property
    def game_versions(self):
        return game_versions(self.path)

    @property
    def tag_prefix(self):
        return "v" if self.latest else f"{self.name}-v"

    def label(self, version=None):
        """The version with its release stage: "3.3.0", "3.3.0-beta", "3.3.0-beta.1" or "3.3.0-alpha".

        Each stage of a version has its own tags and Wago label, so a beta can
        follow an alpha of the same version, beta.1 the beta, and a release all.
        """
        version = version or self.version
        return f"{version}-{self.release_stage}" if self.prerelease else version

    def tag(self, version=None):
        return self.tag_prefix + self.label(version)

    def curseforge_tag(self, version=None):
        """The tag that marks a version as uploaded to CurseForge."""
        return "curseforge-" + self.tag(version)

    def wago_tag(self, version=None):
        """The tag that marks a version as uploaded to Wago: wago-<tag>."""
        return "wago-" + self.tag(version)

    def zip_name(self, version=None):
        return f"{self.name}-{version or self.version}.zip"

    def artifact(self, version=None):
        """The CI artifact holding the tested build."""
        return f"{self.name}-{version or self.version}"

    def dist(self, output):
        """Where build.py writes this addon inside an output folder."""
        return Path(output) / self.name


def load(root=ROOT, *, include_deprecated=False):
    """Releasable addons by folder name; optionally inspect deprecated metadata.

    Internal data and module addons are always discovered through their bundle.
    Retired standalone hosts are absent from the current source tree.
    """
    root = Path(root)
    found = {p.name: Addon(p.name, p) for p in sorted((root / "addons").iterdir())
             if p.is_dir() and tocs(p) and not flag(p, "X-Internal")}
    return {name: addon for name, addon in found.items() if not addon.deprecated or include_deprecated}


def release_metadata(addon):
    """Resolve the same release identity and destinations for discovery and builds."""
    version, project, wago = addon.version, addon.project, addon.wago
    destinations = [("github-release", True), ("curseforge", project), ("wago", wago)]
    return {"title": addon.title, "version": version, "curseforge": project, "wago": wago,
            "publish": [name for name, enabled in destinations if enabled],
            "tag": addon.tag(version), "zip": addon.zip_name(version), "artifact": addon.artifact(version),
            "dist": addon.dist("dist").as_posix()}


def main():
    manifest = {name: release_metadata(addon) for name, addon in load().items()}
    print(json.dumps(manifest, indent=2))


if __name__ == "__main__":
    main()
