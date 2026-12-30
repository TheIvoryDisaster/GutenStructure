# GutenStructure

Personally controlled CI automation and Azure infrastructure for the Meitou Modding Ecosystem.

Standard GitHub-hosted runners build public repositories. Azure is reserved for workloads or artifact storage that need it; there is no Azure compute deployment in this baseline.

## Reusable builds

Call `.github/workflows/build-dotnet.yml` or `build-python.yml` from repository CI, pinned to a reviewed **40-character commit SHA**. The zip keeps the mod's own DLL, every DLL its `meitou.json` lists under `assemblies` (a framework's exported contract) and the `private-assemblies` input (a library only the mod calls). See [caller examples](examples/README.md). These workflows have read-only repository permissions, no Azure authentication, no artifact publication, and no persisted checkout credentials. Repository build/test code is untrusted.

## Reusable mod packaging

`.github/workflows/package-meitou-mod.yml` packs one Meitou code mod and publishes it as a GitHub Release asset in the **calling** repository: a beta channel (immutable `<slug>-<version>-beta.<commit>` prereleases plus a rolling `<slug>-beta`) and a release channel (`<slug>-v<version>`, behind the caller's `release-gate.yml` job). The build runs in a read-only job; the publish job checks out nothing, runs no caller code and uses only the caller's own `GITHUB_TOKEN` with `contents: write`. It accepts no secrets, so no personal or GutenStructure credential reaches organization repositories. See [caller examples](examples/README.md).

## Framework lock

Mod repositories consume framework releases through `meitou.lock.json` and `msbuild/Meitou.Frameworks.targets`: hash-checked downloads, engine and range checks, and a local-clone override. See [framework lock](docs/framework-lock.md). [Framework update](docs/framework-update.md) moves a lock to new framework releases and merges it when the mod's CI passes. [Versioning](docs/versioning.md) says when a framework bumps its minor version, how dependents set their ranges and `gameVersion`, and what an agent does about a breaking change. The [Meitou compatibility watch](docs/meitou-compat.md) checks each mod daily against the newest Meitou release and nightly, opens an issue on a break, and lifts a `gameVersion` cap when a release breaks nothing. [Engine update](docs/engine-update.md) keeps each mod's engine on the newest upstream Meitou build and raises a mod's floor only when RefCheck finds the floor's release lacks something it calls. [What's new](docs/whats-new.md) is the shared window each published mod shows players after an update, compiled in from `msbuild/WhatsNew`. In fork engine mode, a [shared engine](docs/shared-engine.md) clone is built once and then only read, so builds in several mod repositories at once don't lock its files.

## Branch protection (Meitou-Modding-Ecosystem)

Every public repo in the org gets the same rules, applied hourly by **Configure release branch protections** from this repo's `main`
([branch policy](docs/branch-policy.md) is the authoritative table).

| Branch | Needs a PR | Required CI | Approvals |
| --- | --- | --- | --- |
| `beta` | yes | `Development readiness` (build, tests, Play deploy) | none |
| `main` | yes | `Development readiness` | none, or one in a collaborative repo |
| `release` | yes | `Release readiness` (development checks plus upstream and supported-release compatibility and package validation) | none, or one in a collaborative repo |
| any other branch | no | none | none |

- **Collaborative repo:** one with a CODEOWNERS file (`.github/`, root or `docs/`) on its `release` branch, or on its default branch where
  it has no `release`. Who the file names doesn't matter. Its approval can come from anyone with write access except the PR's author.
  A solo repo has no CODEOWNERS file and merges all the way to `release` with no approval.
- **Changing a repo's kind:** add or delete the CODEOWNERS file and promote it to `release`; the next hourly run applies the new count. A
  deletion still needs the one approval on its way into `release`.
- **Bypass:** the owner's `release-debugger` team can merge a main or release PR without its approval. Nothing bypasses the PR or CI.
- **Meitou releases:** each mod's `meitou-compat.yml` checks it daily against the newest Meitou release, the nightly and its floor.
- **Release gate:** a mod's `release.yml` pins `release-gate.yml` and `package-meitou-mod.yml` to a GutenStructure release commit. The
  gate reads the same CODEOWNERS marker, so a repo on an older pin must move to the current release head before its next release.

## Infrastructure and publishing

- [Build inventory](docs/build-inventory.md)
- [Release branch promotion](docs/releases.md)
- [Project synchronization](docs/project-sync.md)
- [Publishing boundary and rollout](docs/publishing.md)
- [Cost assumptions](docs/costs.md)
- [Daily PR digest](docs/pr-digest.md)
- [Promotion descriptions](docs/promotion-description.md)
- [Strip attribution](docs/strip-attribution.md)
- [Beta snapshot pruning](docs/beta-snapshots.md): beta snapshot prereleases deleted daily, pinned ones and each locked framework's newest kept
- [Mod number blocks](docs/numbers.md): each mod's 100-number block for task types and dialogue codes
- [Workshop Watcher](docs/workshop-watcher.md): authors' own PCs upload new GitHub releases to the Steam Workshop
- [Nexus Mods uploads](docs/nexus-mods.md): each release's zip added to a mod's Nexus page, opt-in per repository with its author's key
- [Kenshi commands](docs/kenshi-commands.md): PowerShell commands that publish, update and start mods on an author's PC
- [Terraform module](terraform/README.md)

Publishing is intentionally unavailable until centrally enforced identity and quota checks exist. The Terraform module creates storage containers and retention rules on a **dedicated** storage account; it does not grant workload access or adopt the existing shared account.

## Owner controls

`CODEOWNERS` requests review; it does not enforce approval. Before enabling Azure publishing, apply the [owner controls](docs/owner-controls.md): require PRs and passing CI, block force pushes/deletion, and require no reviewers in this personally owned repository. Only the personal owner should retain administration. Keep repository administration and Azure federation/RBAC administration under personal control. Review repository Actions defaults and third-party action permissions.

Do not commit credentials, state, saved plans or sensitive infrastructure output. Terraform state belongs in a private backend.

## Onboard a new repository

Agent instructions: [onboard-repository skill](.agents/skills/onboard-repository/SKILL.md). Detailed protection setup: [release promotion](docs/releases.md).

1. Inspect the repository's instructions, SDK/engine dependencies, existing tests and packaging requirements. Record actual coverage in the build inventory.
2. Add a small caller for the appropriate reusable build workflow. Pin it to a reviewed GutenStructure **release-branch commit SHA**, use read-only permissions, and run it on development and `release` PRs/pushes. Add a final `Release readiness` check that fails if any required dependency fails or is skipped.
3. Seed `release` from a known stable commit. Add a CODEOWNERS file only to a collaborative repo: its presence on `release` makes main/release need one approval ([branch policy](docs/branch-policy.md)).
4. Preview/apply the protection plan using **Configure release branch protections**, environment **Default**. Current/future public repository reconciliation needs the Meitou-owned administration token to cover All repositories. New repositories receive no Azure permissions automatically.
5. Promote changes through a PR to `release`. Production workflows must pass the central release gate; production tags point at the current release head. Nightlies stay separate. Promote central workflow upgrades through GutenStructure release before updating callers.
6. Add tracking issues to `backlog/project.json`; preview then apply **Synchronize Meitou project**. The Projects token is stored in the **Default environment**, not exposed to build jobs.
7. Enable private Azure artifacts only after the separate broker policy, reader identity, quota checks and reviewed Terraform plan are ready. The current private-artifact audience is **TheIvoryDisaster**.

**Approvals:** see [Branch protection](#branch-protection-meitou-modding-ecosystem).

**GutenStructure exception:** `main`, `beta` and `release` require PRs and passing CI with **zero required reviewers** and no mandatory code-owner review. Agents may validate and merge routine changes through conceptually grouped PRs. Changes requiring your personal testing must target `beta` and wait for your feedback before promotion to `main` or `release`. You remain the sole administrator; no co-owner is required.

Secrets belong in GutenStructure's **Default environment**: `MEITOU_PROJECT_TOKEN` for project updates; `MEITOU_RELEASE_ADMIN_TOKEN` for organization repository protections. Personally owned GutenStructure protections use a separate `GUTENSTRUCTURE_ADMIN_TOKEN`. The Projects-only token cannot administer branch rules. Never put any token in a caller, source file, issue, chat or public artifact.

Organization-wide rulesets require GitHub Team/Enterprise. The free-tier reconciliation path covers future **public** repositories; future private repositories need a separately reviewed private execution path and plan support. Until protections are applied and verified, production gates must remain closed.

Dependency consumers: [Rivalry Core CI and promotion handoff](docs/dependency-consumer-ci.md), including the TWR baseline caller, beta bootstrap, approval requirements and deferred lock/trigger work.

**Historical temporary approval policy (superseded by revision 5):** [revision 3](docs/interim-review-policy.md) replaces the older review counts for public org repos except Husbandry with one native super-maintainers approval. Preserve CI/security; Husbandry remains isolated for custom-check testing. Deployment and caller-pin upgrade evidence must be checked before claiming the rollout is complete.
