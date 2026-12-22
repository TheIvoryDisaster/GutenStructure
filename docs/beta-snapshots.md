# Beta snapshot pruning

Every push to a mod's `beta` publishes an immutable snapshot prerelease `<slug>-<version>-beta.<commit>` and moves the rolling
`<slug>-beta` prerelease ([package-meitou-mod.yml](../.github/workflows/package-meitou-mod.yml), channel beta). Engine updates merge into
`beta` every few hours, so snapshots pile up: hundreds per repository, most of them never downloaded.

[prune-beta-snapshots.yml](../.github/workflows/prune-beta-snapshots.yml) runs daily at 04:41 UTC on the default branch and, in every
Meitou-Modding-Ecosystem repository except the engine fork, deletes the release and the tag of each snapshot except:

- the newest snapshot of each framework that a lock pins (by a snapshot or a production release), so [framework
  update](framework-update.md) still finds the beta channel's candidate;
- every snapshot a `meitou.lock.json` pins on the default branch, `beta`, `main`, `release` or the head of an open pull request, in any
  organization repository. [Framework locks](framework-lock.md) pin snapshots on the beta channel, so a dependent's lock keeps its
  snapshot however old it is.

It never touches production releases (`<slug>-v<version>`), the rolling `<slug>-beta` prerelease (testers' download), or drafts.

A manual run is a dry run that lists what would go, unless **apply** is ticked; **keep** keeps that many of every slug as well (default 0).
Locally, with a token that can read the organization: `python3 scripts/prune_beta_snapshots.py --owner Meitou-Modding-Ecosystem
--exclude MeitouClientSandbox` (add `--apply` to delete; `--keep-locked` sets how many a locked framework keeps, at least 1). It uses the org bot App (`MEITOU_BOT_APP_ID`, `MEITOU_BOT_KEY` in the Default
environment) with contents write and pull requests read; without the App it does nothing. Deletions are paced at one every 1.6 seconds
to stay under GitHub's limit on content-changing requests, so a large backlog takes a while on the first run.

A lock in a repository outside the organization is not read: pin a production release there.
