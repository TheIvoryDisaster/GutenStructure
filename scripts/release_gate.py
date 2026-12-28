"""Require production releases to come from a protected, reviewed release branch."""
import json
import re
import os
import urllib.error
import urllib.request

ALLOWED = {"TheIvoryDisaster/GutenStructure", *("Meitou-Modding-Ecosystem/" + name for name in (
    "MeitouClient", "MeitouClientSandbox", "RivalryCore", "KenshiOracle", "PZAKenshiMotionLab", "TheWastelandRemembers", "PZAMeitouUi", "PZAMeitouUiProbe"))}


# Policy revision 5 (docs/branch-policy.md, kept in revision 7): the owner's one-person team may merge main/release promotion PRs without an approval.
# Pinned by ID, so renaming or recreating a team can't move the bypass. Kept here because this script runs standalone; the branch
# reconciliation imports both.
RELEASE_TEAM = "release-debugger"
RELEASE_TEAM_ID = 20828147


class MissingResource(RuntimeError):
    pass


def allowed_repository(repository):
    return repository == "TheIvoryDisaster/GutenStructure" or bool(re.fullmatch(r"Meitou-Modding-Ecosystem/[A-Za-z0-9_.-]+", repository))


def not_bypassable(ruleset, allowed=()):
    """GitHub returns bypass_actors only to callers who can edit the ruleset, so the workflow token sees no field.

    A hidden list is accepted: the scheduled "Configure release branch protections" run resets it to the policy's list with an
    administration token. A visible list may hold only the actors in <allowed>, and the calling token itself must never be able to
    bypass.
    """
    if ruleset.get("current_user_can_bypass", "never") != "never":
        return False
    return all(actor in allowed for actor in ruleset.get("bypass_actors", []))


def release_bypass(team_id):
    """Policy revision 5: the release team's PR-only bypass of the main/release approval rule (docs/branch-policy.md)."""
    return {"actor_type": "Team", "actor_id": team_id, "bypass_mode": "pull_request"}


OWNER_FILES = (".github/CODEOWNERS", "CODEOWNERS", "docs/CODEOWNERS")


def needs_approval(fetch, repository, default_branch):
    """Policy revision 7: a repository with a CODEOWNERS file on its release branch (its default branch if it has none) needs one approval.

    <fetch> returns None for a missing resource. The release branch is read, not beta, so removing the file to drop the approval has to
    pass the approval itself on its way through main and release.
    """
    branch = "release" if fetch(f"repos/{repository}/branches/release") is not None else default_branch
    return any(fetch(f"repos/{repository}/contents/{path}?ref={branch}") is not None for path in OWNER_FILES)


def validate_rules(rules, details, personal=False, repository=None, release_team=RELEASE_TEAM_ID, approvals=1):
    """At least one enforced PR rule with <approvals> or more approvals must hold without bypass actors.

    Only the main/release approval ruleset may carry the release team's PR-only bypass. Personal repositories need no approval.
    """
    wanted = 0 if personal else approvals
    for rule in rules:
        if rule.get("type") != "pull_request":
            continue
        if rule.get("parameters", {}).get("required_approving_review_count", 0) < wanted:
            continue
        ruleset = details(rule["ruleset_id"])
        stable = ruleset.get("name") == "Meitou main and release approval"
        allowed = [release_bypass(release_team)] if stable else []
        if ruleset.get("enforcement") == "active" and not_bypassable(ruleset, allowed):
            return
    raise RuntimeError("Release branch lacks the required enforced PR/review policy without bypass actors")


def check(api, repository, ref, commit):
    if not allowed_repository(repository):
        raise RuntimeError("Repository is outside the release allowlist")
    if ref != "refs/heads/release" and not ref.startswith("refs/tags/"):
        raise RuntimeError("Production release must run on release or a tag at its current head")
    metadata = api(f"repos/{repository}")
    expected_owner = 17211998 if repository == "TheIvoryDisaster/GutenStructure" else 357134506
    if metadata.get("owner", {}).get("id") != expected_owner:
        raise RuntimeError("Repository owner identity does not match the approved organization/account")
    if repository == "TheIvoryDisaster/GutenStructure" and metadata.get("id") != 1460291356:
        raise RuntimeError("Central repository identity mismatch")
    branch = api(f"repos/{repository}/branches/release")
    if branch["commit"]["sha"] != commit:
        raise RuntimeError("Release commit must exactly match the release branch head")
    personal = repository == "TheIvoryDisaster/GutenStructure"
    approvals = 0 if personal else int(needs_approval(lambda path: optional(api, path), repository, metadata.get("default_branch", "release")))
    rules = api(f"repos/{repository}/rules/branches/release")
    validate_rules(rules, lambda ruleset_id: api(f"repos/{repository}/rulesets/{ruleset_id}"), personal=personal,
                   repository=repository, approvals=approvals)
    print(f"PASS: release head and enforced PR rule ({approvals} approval(s), release team PR bypass only) verified")


def optional(api, path):
    """<api>'s answer, or None where the resource is missing."""
    try:
        return api(path)
    except MissingResource:
        return None


def main():
    token = os.environ["GH_TOKEN"]
    def api(path):
        request = urllib.request.Request("https://api.github.com/" + path,
            headers={"Authorization": "Bearer " + token, "Accept": "application/vnd.github+json",
                     "X-GitHub-Api-Version": "2022-11-28", "User-Agent": "GutenStructure-release-gate"})
        try:
            with urllib.request.urlopen(request, timeout=20) as response:
                return json.load(response)
        except urllib.error.HTTPError as error:
            if error.code == 404:
                raise MissingResource("Required release resource is missing") from None
            raise RuntimeError(f"Cannot verify release protection (HTTP {error.code}); publishing is blocked") from None
    check(api, os.environ["GITHUB_REPOSITORY"], os.environ["GITHUB_REF"], os.environ["GITHUB_SHA"])


if __name__ == "__main__":
    main()
