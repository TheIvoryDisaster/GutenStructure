# Engine update

[engine-update.yml](../.github/workflows/engine-update.yml) keeps each mod repository's `engine` submodule on the newest upstream Meitou
build, so mods are always developed against the Meitou that testers run. It follows [versioning](versioning.md).

## Set up a caller

`.github/workflows/engine-update.yml` in the mod repository:

```yaml
name: Engine update
on:
  schedule:
    - cron: '7 8,9 * * *'
  workflow_dispatch:
permissions:
  contents: read
jobs:
  update:
    permissions:
      contents: write
      pull-requests: write
      actions: write
    uses: TheIvoryDisaster/GutenStructure/.github/workflows/engine-update.yml@<commit>
    with:
      tools-ref: <commit>
    secrets:
      app-id: ${{ secrets.MEITOU_BOT_APP_ID }}
      app-key: ${{ secrets.MEITOU_BOT_KEY }}
```

Engine moves run once a night, 08:07 UTC (3:07 AM New York in winter, 4:07 AM in summer), so their CI never competes with the day's
work for the org's runners. The 09:07 run only matters when GitHub dropped the first (it drops scheduled runs under load); after a move it
finds the engine current and ends. Run it by hand (`workflow_dispatch`) for a move that can't wait. A repository with only `main` uses
`base: main`.

Secrets `app-id`/`app-key` (optional, passed by name, never `secrets: inherit`): the org bot GitHub App (org secrets `MEITOU_BOT_APP_ID`,
`MEITOU_BOT_KEY`; Contents and Pull requests read/write). With them the PR is opened with the App's token, so the caller's `pull_request`
CI runs on it, beta's required check counts it and the PR's auto-merge merges it once that run's Development readiness passes. Without them
the PR (workflow token) gets no `pull_request` CI: the workflow dispatches CI itself and a maintainer merges the PR.

Repository settings > General > Pull Requests: "Allow auto-merge". With it the job ends as soon as the PR is open; without it the job holds
a runner while CI waits in the org's queue, which with every repository updating at once is most of a move's time.

Inputs: `base` (default `beta`), `ci-workflow` (default `ci.yml`, must accept `workflow_dispatch`), `test-project` (default `.`), `merge`
(default `true`), `bump-only` (space-separated package folders; see below), `tools-ref` (the same commit as the `uses:` pin),
`dotnet-version`.

## What it does

- Picks the newest tag of VlcekM/MeitouClient: a nightly (`vX.Y.Z-nightly.<date>[.<n>]`, built from `master` twice a day when the game
  changed) or a full release, whichever is newer in SemVer.
- Does nothing when the engine is already on it, or when `meitou.lock.json` locks frameworks: that repository follows its frameworks' engine,
  and [framework-update](framework-update.md) moves it once the framework has moved.
- Otherwise moves the `engine` submodule to the tag's commit and adds `-p:ApiCompatValidateAssemblies=false` to `Directory.Build.rsp`
  when it lacks it. The floors stay ([versioning](versioning.md), "`gameVersion`").
- Builds and tests on the new engine, runs the floor check below, commits to `engine-update/upstream`, opens `Meitou: Move engine to
  <tag>` (labelled `needs-release` when a floor rose) and turns on its auto-merge, so it merges once the caller's CI passes Development
  readiness (with the bot App; see Secrets above).
- A red PR stays open: the new Meitou broke something. Port it in that PR (skill `meitou-engine-release`).

## Floor check

`scripts/floor_fit.py` builds each mod with a `gameVersion` floor and runs RefCheck on its assemblies against the Meitou releases from the
floor up to the pinned tag: every full release in that span, then the pinned tag when it is a nightly.

- The oldest of them has every engine member the mod calls: the floor stays.
- Otherwise the floor rises to the oldest one that has them (a cap at or below it goes), a version already released moves to the next
  patch (`scripts/release_bump.py`) with a "Works with Meitou X.Y.Z and newer" entry at the top of the mod's `changes.json` when it keeps
  one (`<Folder>/changes.json`: its What's new list, newest first, each entry `{"version": "...", "lines": ["..."]}`). With `bump-only` (a
  repository of several packages, e.g. KenshiRaces' core and its race packs) only the named folders' versions move; every other package
  gets its raised floor but keeps its version, so it releases nothing until its own next change.
- A mod that locks frameworks also needs each framework's own floor (framework-update).
- `Directory.Build.rsp`'s stamp follows the lowest floor in the repository.
- A failed check (a release that can't be downloaded) keeps the PR open with a note.

framework-update runs the same floor check after it moves the engine to a lock's commit.

## What it costs players

Nothing, unless the floor check raises a floor: an engine move alone keeps every Meitou the mod supported. A floor raised to a nightly's
release admits only that nightly and later; players on the newest full release can't load a mod released from it until the next full
release ships, and the [Meitou compatibility watch](meitou-compat.md) warns about it.
