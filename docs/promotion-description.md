# Promotion descriptions

Every pull request into `main` or `release` gets its description written from its commit messages, and rewritten on every push.

- One bullet per commit subject, in the order subjects first appear, with the short SHAs of every commit carrying it and each distinct
  commit body indented under it. Merge commits are left out; a final paragraph of git trailers is dropped, and Claude attribution
  (`Co-Authored-By: Claude`, `Claude-Session`, `Generated with Claude Code`, session links, `Requested by` lines, project thread links)
  wherever it stands; `@names`
  are put in code so nobody is notified.
- The generated part sits between `<!-- promotion-description:start -->` and `<!-- promotion-description:end -->`. Text above the start
  marker and below the end marker is kept. The first run keeps only the hidden attribution comment and replaces the rest: write
  notes below the end marker.
- GitHub lists at most 250 commits of a pull request; the description says so when there are more. Bodies are left out when the
  description would pass 60,000 characters.
- It is never a required check and edits only the description. Script: `scripts/promotion_body.py`; tests `tests/test_promotion_body.py`.

## Per repository (instant)

`.github/workflows/promotion-description.yml` in the repository (MeitouModTemplate has it, so repositories created from it start with it):

```yaml
name: Promotion description

on:
  pull_request:
    branches: [main, release]
    types: [opened, reopened, synchronize]

permissions:
  contents: read

jobs:
  describe:
    permissions:
      contents: read
      pull-requests: write
    uses: TheIvoryDisaster/GutenStructure/.github/workflows/promotion-description.yml@<commit>
    with:
      tools-ref: <commit>
```

Pin both to the same GutenStructure commit. Pull requests from forks get a read-only token and are skipped here; the sweep covers them.

## Org sweep (every other repository)

`.github/workflows/promotion-description-sweep.yml` runs at :07 and :37 every hour from GutenStructure's default branch and rewrites every
open pull request into `main` or `release` in each unarchived Meitou-Modding-Ecosystem repository the org bot App is installed on, except
MeitouClientSandbox (its `main` mirrors upstream). New repositories are covered once the App is installed on them ("All repositories"
covers them without a step). It needs the App's ID and private key as secrets `MEITOU_BOT_APP_ID` and `MEITOU_BOT_KEY` in GutenStructure's
**Default** environment (the org secrets of those names do not reach this user-owned repository; the Default environment's existing tokens
are scoped to Projects and repository administration, not pull requests), and the App's **Pull requests: Read and write** permission. Without the secrets the run does nothing. Run it by hand from Actions → Promotion description sweep.
