# Beta snapshot pruning

Every push to a mod's `beta` publishes an immutable snapshot prerelease `<slug>-<version>-beta.<commit>` and moves the rolling
`<slug>-beta` prerelease ([package-meitou-mod.yml](../.github/workflows/package-meitou-mod.yml), channel beta). Engine updates merge into
`beta` every few hours, so snapshots pile up: hundreds per repository, most of them never downloaded.

[prune-beta-snapshots.yml](../.github/workflows/prune-beta-snapshots.yml) runs daily at 04:41 UTC on the default branch and, in every
Meitou-Modding-Ecosystem repository except the engine fork, deletes the release and the tag of each snapshot except:

- the newest 5 snapshots of each slug (a repository with several mods, such as KenshiRaces, keeps 5 per mod);
- every snapshot a `meitou.lock.json` pins on the default branch, `beta`, `main`, `release` or the head of an open pull request, in any
  organization repository. [Framework locks](framework-lock.md) pin snapshots on the beta channel, so a dependent's lock keeps its
  snapshot however old it is.

It never touches production releases (`<slug>-v<version>`), the rolling `<slug>-beta` prerelease, or drafts. The newest snapshot of each
slug always stays, so [framework update](framework-update.md) still finds the beta channel's candidate.

A manual run is a dry run that lists what would go, unless **apply** is ticked; **keep** changes the number kept per slug (at least 1).
Locally, with a token that can read the organization: `python3 scripts/prune_beta_snapshots.py --owner Meitou-Modding-Ecosystem
--exclude MeitouClientSandbox` (add `--apply` to delete). It uses the org bot App (`MEITOU_BOT_APP_ID`, `MEITOU_BOT_KEY` in the Default
environment) with contents write and pull requests read; without the App it does nothing. Deletions are paced at one every 1.6 seconds
to stay under GitHub's limit on content-changing requests, so a large backlog takes a while on the first run.

A lock in a repository outside the organization is not read: pin a production release there, or keep that snapshot by raising
**keep**.
