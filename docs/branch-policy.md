# Organization branch policy

Applies to every Meitou-Modding-Ecosystem repo. **This table is the owner's approved design (2026-11-25, approvals changed 2026-12-28).
Change it only when the owner asks; code, other docs and agents follow it, not the reverse.**

| Branch | Purpose | Required CI | Review policy |
| --- | --- | --- | --- |
| beta | Integrate development using sandbox hooks | Sandbox build, tests, Play deployment, applicable code scanning (`Development readiness`) | PR required, zero approvals |
| main | Assemble and review a release candidate | Same development checks as beta | PR required; zero approvals, or **one** in a collaborative repo |
| release | Publish a production version | Development checks, upstream source compatibility, supported release compatibility, complete package validation (`Release readiness`) | PR required; zero approvals, or **one** in a collaborative repo |
| Ordinary branches (feature, master, fork) | Work in progress | None | No protection |

A collaborative repo is one with a CODEOWNERS file (`.github/`, root or `docs/`) on its `release` branch, or on its default branch where it
has no `release`; who the file names doesn't matter. Its one approval comes from anyone with write access but the author (GitHub never
counts an author's own), a code owner or not. A solo repo has no CODEOWNERS file. The marker is read from `release` so that removing it has
to pass the approval on its way there. A mod matures on `main` while its
engine hooks await upstream adoption; promotion to `release` is the compatibility boundary. The owner's `release-debugger` team (one person)
may bypass the main/release approval through a PR when necessary; CI is never bypassed, and GitHub logs each bypass in the ruleset insights.

## Enforcement structure

`scripts/development_branch_policy.py` (revision 7 in `backlog/releases.json`) implements the table as four rulesets per repo:

- **Meitou mandatory PR and CI**: beta/main/release; PR required, `Development readiness` (plus any existing build/security checks)
  required, force-push and deletion blocked, no bypass.
- **Meitou beta maintainer review**: beta; zero approvals.
- **Meitou main and release approval**: main/release; one approval in a collaborative repo (stale approvals dismissed), else zero;
  `release-debugger` PR-only bypass.
- **Meitou production compatibility**: release; `Release readiness` required, no bypass.

Independent security rules (code scanning, signatures) are kept. `release-debugger` is pinned by ID (`RELEASE_TEAM_ID` = 20828147 in
`scripts/release_gate.py`): reconciliation and the release gate accept a bypass only for that ID, so renaming or recreating the team
grants nothing until the ID is updated through a PR.

Direct pushes are the owner's exception, per repo: `direct_push_teams` in `backlog/releases.json` maps a repository to a team that may
push straight to `beta` and `main`, past PRs and CI (an "always" bypass on the first three rulesets). Today only Kenshi-Wiki has one,
`kenshi-wiki-pushers`, which has no `release` branch. Membership is managed in the team; a team that doesn't exist is skipped and listed under
`direct_push_teams_missing` in the run's report. Any other ruleset on these branches is reduced to its independent security rules with no
bypass, so a hand-made bypass list is cleared within the hour: change the team or this map instead.

## Current and future repositories

The authoritative configuration is `backlog/releases.json` revision 7, implemented in `scripts/development_branch_policy.py`. **Configure release branch protections** runs hourly at minute 17 on GutenStructure main, and can be dispatched manually (organization, preview first, then apply). It discovers live public repositories under immutable org ID 357134506, including new repos and renames; the selected team receives repository write access if needed. Existing CI contexts are preserved/deduplicated; new repositories require `Release readiness` unless explicitly configured otherwise.

GitHub repository templates do **not** inherit rulesets, team assignments, environment settings or branches other than the default. MeitouModTemplate's `.github/workflows/branches.yml` creates `beta`, `main` and `release` on a new repo's first push (and weekly), with the workflow token, so creating `release` publishes nothing; existing repos without it get the branches by hand the same way (from `beta`, without running workflows). MeitouModTemplate supplies CI/source; scheduled discovery applies policy to each new public repo on its next run (up to about one hour, not immediate). Dispatch reconciliation during onboarding before relying on protected merges. Ensure the organization administration token covers All repositories, repository Administration read/write and Members read. No author build receives this token.

Organization-wide rulesets require compatible plan and organization-level permissions. Where unavailable, this scheduled per-repository reconciliation is the supported free-tier path. Future private repos need their plan/protection/execution permissions reviewed before coverage can be claimed; current org repos are public. The pipeline reports/fails on unsupported scope instead of exposing private names/code or weakening rules silently.

Required branch rules may target branches before they exist. Onboard their source and workflow through PRs; an expected check with no matching workflow will wait forever, so verify actual check runs on each relevant branch. CI requirements are not removed to accommodate missing workflows. See the completion report for existing readiness gaps.

## Publishing and safe promotion

The central release gate (`scripts/release_gate.py`) reads the same CODEOWNERS marker and requires an enforced PR rule on `release` with
at least the approvals the table gives that repo. It still requires the current release head, matching tag/source identity and no visible release bypass other than the `release-debugger` PR-only bypass; hidden bypass lists rely on the scoped administration read-back/reconciliation. Historical workflow pins keep their old behavior: upgrade the caller's release gate and isolated publisher pins together through a reviewed PR after central release promotion. No tag or public mod release is created by changing protections.

GutenStructure is personally owned, outside this org: its PR+CI/zero-reviewer exception is unchanged. The custom App is no longer required. Remove/revoke its unused pilot key/environment/installation only after confirming no other intended consumer; never place it in organization workflows.
