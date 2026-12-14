"""Raises a mod's Meitou floor only where the floor's release lacks something the mod calls (docs/versioning.md, "`gameVersion`").

Runs after engine-update or framework-update moved the engine, on the built repository. For each mod (a top-level folder holding meitou.json
and <Folder>/<Folder>.csproj) with a `gameVersion` floor, RefCheck checks the mod's assemblies against the Meitou releases from the floor up
to the pinned engine's tag: every full release in that span, then the pinned tag itself when it is a nightly. The floor stays when the
oldest of them has everything the mod calls; otherwise it moves to the oldest one that has. A mod that locks frameworks also needs each
framework's own floor, as the loader refuses the framework, and the mod with it, below it.

A raised floor moves `gameVersion`, bumps a released version to the next patch with a line in changes.json (scripts/engine_update.py), and
keeps Directory.Build.rsp's stamp at the lowest floor in the repository, so no mod references a newer engine than its floor admits.
Appends its notes to --summary.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path
from typing import Callable

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from scripts.engine_update import MEITOU, RSP_STAMP, floor_of, move_manifests, move_rsp, own_releases, remote_tags, tag_of
from scripts.framework_update import format_version, parse_version
from scripts.meitou_compat import Mod, Release, build, download, find_mods, framework_assemblies, parse_tags, refcheck


# region Choosing the floor

def candidates(full: list[Release], nightly: list[Release], floor: tuple[int, int, int], pinned: str | None) -> list[Release]:
    """The releases to try, oldest first: each full release from the floor up to the pinned tag, then the pinned tag when it is a nightly.
    Without a pinned tag (a fork commit) every full release from the floor up."""
    pinned_release = next((r for r in [*full, *nightly] if r.tag == pinned), None)
    span = [r for r in full if r.version >= floor and (pinned_release is None or r.version <= pinned_release.version)]
    if pinned_release is not None and pinned_release.nightly:
        span.append(pinned_release)
    return span


def fitted(floor: tuple[int, int, int], tried: list[Release], passes: Callable[[Release], bool]) -> tuple[int, int, int] | None:
    """The floor the mod needs: None when the oldest release tried has everything it calls (or nothing can be tried), else the version of
    the oldest release that has. When none has, the newest tried: the mod needs at least the pinned engine."""
    for index, release in enumerate(tried):
        if passes(release):
            return None if index == 0 or release.version <= floor else release.version
    return tried[-1].version if tried and tried[-1].version > floor else None


def framework_floor(frameworks: list[tuple[str, Path, str]]) -> tuple[int, int, int] | None:
    """The highest floor among the locked frameworks' own gameVersion ranges."""
    floors = [f for _, _, range_text in frameworks if (f := floor_of(range_text)) is not None]
    return max(floors, default=None)

# endregion

# region The repository

def lowest_floor(root: Path) -> tuple[int, int, int] | None:
    floors = [f for path in root.glob("*/meitou.json")
              if (f := floor_of(json.loads(path.read_text(encoding="utf-8")).get("gameVersion", ""))) is not None]
    return min(floors, default=None)


def rsp_stamp(root: Path) -> tuple[int, int, int] | None:
    rsp = root / "Directory.Build.rsp"
    match = RSP_STAMP.search(rsp.read_text(encoding="utf-8")) if rsp.exists() else None
    return parse_version(match.group(1)) if match else None


def pinned_commit(root: Path) -> str:
    """The engine commit checked out now (the update moved it without committing)."""
    return subprocess.run(["git", "-C", str(root / "engine"), "rev-parse", "HEAD"], check=True, capture_output=True, text=True).stdout.strip()


def needs(mod: Mod, tried: list[Release], tool: Path, cache: Path, log: list[str]) -> tuple[int, int, int] | None:
    """The floor RefCheck says the mod needs, or None when its floor already has everything."""
    def passes(release: Release) -> bool:
        folder = download(release, cache)
        missing = [m for assembly in mod.assemblies for m in refcheck(tool, assembly, folder)[0]]
        if missing:
            log.append(f"- `{mod.folder}` against {release.tag}: missing " + ", ".join(f"`{m}`" for m in missing[:5])
                       + (f" and {len(missing) - 5} more" if len(missing) > 5 else ""))
        return not missing
    return fitted(floor_of(mod.game_version), tried, passes)

# endregion


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--root", type=Path, default=Path("."))
    parser.add_argument("--refcheck", type=Path, required=True, help="RefCheck.dll, built from tools/refcheck")
    parser.add_argument("--out", type=Path, required=True, help="Where the mods are built")
    parser.add_argument("--cache", type=Path, default=Path("/tmp/meitou-releases"))
    parser.add_argument("--engine", help="The pinned engine commit (default: engine's checked-out HEAD)")
    parser.add_argument("--summary", type=Path, help="Appends the notes here")
    parser.add_argument("--bump-only", action="append", metavar="FOLDER",
                        help="Only this package folder's released version moves to the next patch (repeatable); the others keep theirs")
    args = parser.parse_args(argv)

    root = args.root.resolve()
    tags = remote_tags(MEITOU)
    full, nightly = parse_tags(list(tags))
    pinned = tag_of(tags, args.engine or pinned_commit(root))
    frameworks = framework_assemblies(root)
    least = framework_floor(frameworks)

    raised: dict[str, tuple[int, int, int]] = {}
    log: list[str] = []
    for mod in find_mods(root):
        floor = floor_of(mod.game_version)
        if floor is None:
            continue
        build(root, mod, args.out)
        need = needs(mod, candidates(full, nightly, floor, pinned), args.refcheck, args.cache, log)
        if least is not None and least > max(floor, need or floor):
            need = least
        if need is not None:
            raised[mod.folder] = need

    notes: list[str] = []
    if raised:
        move_manifests(root, raised, own_releases(), notes, set(args.bump_only) if args.bump_only else None)
    lowest = lowest_floor(root)
    if lowest is not None and rsp_stamp(root) not in (None, lowest):
        move_rsp(root, lowest, notes)

    floors = ", ".join(f"`{m.folder}` {format_version(floor_of(m.game_version))}" for m in find_mods(root) if floor_of(m.game_version))
    body = ["", "**Floor check** (RefCheck against the releases from each floor up to the pinned engine, GutenStructure scripts/floor_fit.py):",
            ""]
    body += [*log, *notes] if raised or notes else [f"- Every floor stays ({floors}): its release has everything the mod calls."]
    if raised:
        body += ["", "**Needs a release** for players to get the raised floor."]
    print("\n".join(body))
    if args.summary:
        with args.summary.open("a", encoding="utf-8") as summary:
            summary.write("\n".join(body) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
