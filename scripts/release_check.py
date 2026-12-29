"""Check whether the supported Highground version needs publication.

Release discovery excludes deprecated standalone hosts, so imported feature
changes do not require legacy version bumps. The comparison helpers retain
shared-source checks for regression fixtures with multiple release targets.

  python3 scripts/release_check.py Highground [--github-output FILE]
Prints the verdict; writes publish=true|false and status=STATUS to FILE. Exit 0
either way.
"""
import argparse
from collections import namedtuple
from pathlib import Path
import re
import subprocess

import addons
import build

PUBLISH, WAITING, PUBLISHED = "publish", "waiting", "published"  # verdict statuses
Verdict = namedtuple("Verdict", "status reason")


def git(*args):
    return subprocess.run(["git", *args], cwd=addons.ROOT, check=True, capture_output=True, text=True).stdout


RANK = {"alpha": 0, "beta": 1, None: 2}  # a version's alphas, then its betas, then its release


def last_tag(addon):
    """Newest published tag of this addon (vX.Y.Z, vX.Y.Z-beta, vX.Y.Z-beta.1 or vX.Y.Z-alpha), or None."""
    prefix = addon.tag_prefix
    pattern = re.escape(prefix) + f"({addons.VERSION})(?:-{addons.STAGE})?"
    newest = None
    for tag in git("tag", "--list", f"{prefix}*").split():
        match = re.fullmatch(pattern, tag)
        if match:
            key = ([int(n) for n in match.group(1).split(".")], RANK[match.group(2)], int(match.group(3) or 0))
            if newest is None or key > newest[0]:
                newest = (key, tag)
    return newest and newest[1]


def published(addon, version):
    """Every place the addon goes has its tag: GitHub release, CurseForge, Wago."""
    tags = {addon.tag(version)}
    if addon.project:
        tags.add(addon.curseforge_tag(version))
    if addon.wago:
        tags.add(addon.wago_tag(version))
    if not all(git("tag", "--list", tag).strip() for tag in tags):
        return False
    # Peel annotated recovery tags as well as ordinary lightweight upload tags.
    commits = git("rev-parse", *(f"refs/tags/{tag}^{{commit}}" for tag in sorted(tags))).splitlines()
    if len(set(commits)) != 1 or len(commits) != len(tags):
        raise ValueError(f"Release and upload tags must point to the same commit: {', '.join(sorted(tags))}")
    return True


def sources(addon):
    """Repository paths of the files an addon's package holds (links resolved)."""
    root = addon.path.parent.parent.resolve()
    return {path.resolve().relative_to(root).as_posix() for path in build.package_sources(addon).values()}


def changed_since(tag, paths):
    if not paths:
        return []
    if not tag:
        return sorted(paths)
    changed = git("diff", "--no-renames", "--name-only", "-z", tag, "HEAD", "--", *sorted(paths))
    return [p for p in changed.split("\0") if p in paths]


def decide(addon, versions, unpublished, shared_changed):
    """Pure verdict for addon.

    versions: {addon: version}; unpublished: {addon: bool}; shared_changed:
    {other addon: files it shares with addon that changed since its last tag}.
    """
    if not unpublished[addon]:
        return Verdict(PUBLISHED, f"{addon} {versions[addon]} is already published")
    waiting = [other for other in versions
               if other != addon and shared_changed.get(other) and not unpublished[other]]
    if waiting:
        names = ", ".join(waiting)
        files = sorted({f for o in waiting for f in shared_changed[o]})
        more = f" (and {len(files) - 3} more)" if len(files) > 3 else ""
        return Verdict(WAITING, f"{addon} {versions[addon]} waits for {names}: shared files changed since "
                                f"{names}'s last release ({', '.join(files[:3])}{more}). "
                                f"Bump {names} too so both ship the same code.")
    return Verdict(PUBLISH, f"{addon} {versions[addon]} can be published")


def check(name, found):
    """Verdict for addon name among found ({name: Addon}), from the git tags and history."""
    versions = {n: a.label() for n, a in found.items()}
    unpublished = {n: not published(a, a.version) for n, a in found.items()}
    mine = sources(found[name])
    shared_changed = {other: changed_since(last_tag(a), mine & sources(a))
                      for other, a in found.items() if other != name}
    return decide(name, versions, unpublished, shared_changed)


def main():
    found = addons.load()
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("addon", choices=found)
    parser.add_argument("--github-output", type=Path)
    args = parser.parse_args()
    verdict = check(args.addon, found)
    print(("::warning::" if verdict.status == WAITING else "::notice::") + verdict.reason)
    if args.github_output:
        with args.github_output.open("a", encoding="utf-8") as out:
            out.write(f"publish={'true' if verdict.status == PUBLISH else 'false'}\nstatus={verdict.status}\n")


if __name__ == "__main__":
    main()
