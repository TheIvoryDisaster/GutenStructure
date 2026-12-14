"""One-off audit: the oldest full Meitou release each mod's current source runs on (RefCheck), for setting floors by hand.

Builds each mod in --root, then walks the full releases from newest to oldest; a mod's oldest release is the last one before the first that
lacks an engine member it calls or whose code-mod API is below the mod's apiVersion. Prints one JSON line per mod.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from scripts.meitou_compat import api_version, build, download, find_mods, framework_assemblies, parse_tags, refcheck, remote_tags, MEITOU


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--refcheck", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--cache", type=Path, required=True)
    parser.add_argument("--repo", required=True)
    parser.add_argument("--oldest", default="0.20.0")
    args = parser.parse_args()
    root = args.root.resolve()
    full, _ = parse_tags(remote_tags(MEITOU))
    oldest = tuple(int(p) for p in args.oldest.split("."))
    full = [r for r in full if r.version >= oldest]
    mods = find_mods(root)
    built = {}
    for mod in mods:
        try:
            build(root, mod, args.out)
            built[mod.folder] = True
        except Exception as error:  # noqa: BLE001
            built[mod.folder] = f"build failed: {error}"
    frameworks = [{"assembly": label, "gameVersion": rng} for label, _, rng in framework_assemblies(root)]
    for mod in mods:
        manifest = json.loads(mod.manifest.read_text(encoding="utf-8"))
        row = {"repo": args.repo, "mod": mod.folder, "version": manifest.get("version"), "apiVersion": manifest.get("apiVersion"),
               "gameVersion": mod.game_version, "frameworks": frameworks}
        if built[mod.folder] is not True:
            row["error"] = built[mod.folder]
            print(json.dumps(row), flush=True)
            continue
        ok = None
        for release in reversed(full):
            try:
                folder = download(release, args.cache)
            except Exception as error:  # noqa: BLE001
                row["stop"] = f"{release.tag}: no download ({error})"
                break
            api = api_version(args.refcheck, folder)
            if (manifest.get("apiVersion") or 1) > (api or 1):
                row["stop"] = f"{release.tag}: code-mod API {api} < apiVersion {manifest.get('apiVersion')}"
                break
            missing = [m for a in mod.assemblies for m in refcheck(args.refcheck, a, folder)[0]]
            if missing:
                row["stop"] = f"{release.tag}: missing " + "; ".join(missing[:6]) + (f" (+{len(missing) - 6})" if len(missing) > 6 else "")
                break
            ok = release.tag
        row["oldest"] = ok
        print(json.dumps(row), flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
