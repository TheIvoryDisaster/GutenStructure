"""Writes the description of a pull request into main or release from the commit messages in it (docs/promotion-description.md).

The generated part sits between two markers. Text above the start marker (the project attribution lines) and below the end marker
(notes a person adds) is kept on every run. The first run, before any markers exist, keeps only the leading attribution lines.

    update --repo OWNER/NAME --pr N     rewrites one pull request (GH_TOKEN)
    sweep --owner ORG [--exclude NAME]  rewrites every open pull request into main or release in the repositories the token reaches
                                        that promote beta -> main -> release (they have a beta branch)
    restore --repo OWNER/NAME --pr N    puts back the last description written before the generated one (GraphQL edit history)
"""
import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.request

API = "https://api.github.com/"
BASES = ("main", "release")
START = "<!-- promotion-description:start -->"
END = "<!-- promotion-description:end -->"
MAX_COMMITS = 250
MAX_LENGTH = 60000
ATTRIBUTION = re.compile(r"^(<!-- claude-projects-attribution:.*-->|_Requested by .*_)\s*$")
TRAILER = re.compile(r"^[A-Za-z][A-Za-z0-9-]*: \S")
MENTION = re.compile(r"(?<![\w`/])@([A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)")


#region Body

def is_merge(commit):
    """True for a merge commit (two or more parents)."""
    return len(commit.get("parents") or []) > 1


def defuse(text):
    """Wraps @names in code so the description notifies nobody."""
    return MENTION.sub(r"`@\1`", text)


def strip_trailers(lines):
    """Drops the final paragraph when every line in it is a git trailer (Co-Authored-By, Signed-off-by, Claude-Session...)."""
    while lines and not lines[-1].strip():
        lines = lines[:-1]

    start = len(lines)
    while start > 0 and lines[start - 1].strip():
        start -= 1

    last = lines[start:]
    if last and all(TRAILER.match(line) for line in last):
        lines = lines[:start]

    while lines and not lines[-1].strip():
        lines = lines[:-1]
    return lines


def split_message(message):
    """Returns the subject line and the body (trailers removed) of a commit message."""
    lines = message.replace("\r\n", "\n").split("\n")
    subject = lines[0].strip()
    body = strip_trailers(lines[1:])
    while body and not body[0].strip():
        body = body[1:]
    return subject, "\n".join(body)


def group_commits(commits):
    """Groups non-merge commits by subject, in the order each subject first appears: [(subject, [short shas], [distinct bodies])]."""
    groups = {}
    for commit in commits:
        if is_merge(commit):
            continue

        subject, body = split_message(commit["commit"]["message"])
        shas, bodies = groups.setdefault(subject, ([], []))
        shas.append(commit["sha"][:7])
        if body and body not in bodies:
            bodies.append(body)
    return [(subject, shas, bodies) for subject, (shas, bodies) in groups.items()]


def render_group(subject, shas, bodies, with_bodies):
    """One bullet: the subject, its commits, and each distinct body indented under it."""
    refs = ", ".join(f"`{sha}`" for sha in shas)
    lines = [f"- {defuse(subject)} ({refs})"]
    if not with_bodies:
        return lines

    for body in bodies:
        lines.append("")
        lines.extend(f"  {line}" if line.strip() else "" for line in defuse(body).split("\n"))
    return lines


def render_section(groups, total, merges, with_bodies):
    """The generated part, markers included."""
    listed = sum(len(shas) for _, shas, _ in groups)
    note = f"Written from the {listed} commit{'s' if listed != 1 else ''} in this pull request"
    if merges:
        note += f", leaving out {merges} merge commit{'s' if merges != 1 else ''}"
    note += ". It is rewritten on every push; notes below the end marker are kept."

    lines = [START, "## Changes", "", note]
    if total > MAX_COMMITS:
        lines.append(f"GitHub lists only the first {MAX_COMMITS} of the {total} commits.")
    if not with_bodies:
        lines.append("Commit bodies are left out to fit GitHub's size limit.")

    lines.append("")
    if not groups:
        lines.append("- No commits besides merges.")
    for group in groups:
        lines.extend(render_group(*group, with_bodies))
    lines.append(END)
    return "\n".join(lines)


def surroundings(existing):
    """The text kept above and below the generated part of the current description."""
    existing = (existing or "").replace("\r\n", "\n")
    if START in existing and END in existing.split(START, 1)[1]:
        head, rest = existing.split(START, 1)
        return head, rest.split(END, 1)[1]

    kept = []
    for line in existing.split("\n"):
        if ATTRIBUTION.match(line):
            kept.append(line)
        elif line.strip():
            break
    return ("\n".join(kept) + "\n\n" if kept else ""), ""


def build_body(existing, commits, total=None):
    """The new description: the kept head, the generated part from the commits, the kept tail."""
    head, tail = surroundings(existing)
    groups = group_commits(commits)
    merges = sum(1 for commit in commits if is_merge(commit))
    total = len(commits) if total is None else total

    body = head + render_section(groups, total, merges, True) + tail
    if len(body) > MAX_LENGTH:
        body = head + render_section(groups, total, merges, False) + tail
    return body[:MAX_LENGTH]

#endregion


#region GitHub

def request(path, token, body=None, method=None):
    """Sends one REST request and returns the decoded response."""
    data = None if body is None else json.dumps(body).encode()
    headers = {"Accept": "application/vnd.github+json", "User-Agent": "gutenstructure-promotion-description",
               "Authorization": f"Bearer {token}"}
    if data is not None:
        headers["Content-Type"] = "application/json"

    req = urllib.request.Request(API + path, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=60) as response:
        return json.load(response)


def paged(path, token, key=None, limit=None):
    """Every item of a paginated list, 100 per page, up to limit."""
    items, page = [], 1
    while limit is None or len(items) < limit:
        separator = "&" if "?" in path else "?"
        batch = request(f"{path}{separator}per_page=100&page={page}", token)
        batch = batch[key] if key else batch
        items.extend(batch)
        if len(batch) < 100:
            break
        page += 1
    return items if limit is None else items[:limit]


def update(repo, number, token):
    """Rewrites one pull request's description when it targets main or release; returns True when it changed."""
    pull = request(f"repos/{repo}/pulls/{number}", token)
    if pull["base"]["ref"] not in BASES or pull["state"] != "open":
        return False

    commits = paged(f"repos/{repo}/pulls/{number}/commits", token, limit=MAX_COMMITS)
    body = build_body(pull.get("body"), commits, pull.get("commits"))
    if body == (pull.get("body") or "").replace("\r\n", "\n"):
        return False

    request(f"repos/{repo}/pulls/{number}", token, {"body": body}, "PATCH")
    return True


def has_branch(repo, branch, token):
    """True when the repository has the branch."""
    try:
        request(f"repos/{repo}/branches/{branch}", token)
        return True
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return False
        raise


def sweep(owner, token, exclude):
    """Rewrites every open pull request into main or release in the installation's repositories of owner that have a beta branch.

    In a repository without beta, main is where everyday work lands, so its pull requests keep the descriptions people write.
    """
    repos = paged("installation/repositories", token, key="repositories")
    failures = 0
    for repo in repos:
        if repo["archived"] or repo["owner"]["login"].lower() != owner.lower() or repo["name"] in exclude:
            continue
        if not has_branch(repo["full_name"], "beta", token):
            continue

        for pull in paged(f"repos/{repo['full_name']}/pulls?state=open", token):
            if pull["base"]["ref"] not in BASES:
                continue
            try:
                if update(repo["full_name"], pull["number"], token):
                    print(f"Updated {repo['full_name']}#{pull['number']}")
            except urllib.error.HTTPError as error:
                failures += 1
                print(f"::warning::{repo['full_name']}#{pull['number']}: HTTP {error.code}")
    return failures

EDITS_QUERY = """
query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) {
    pullRequest(number: $number) { userContentEdits(first: 50) { nodes { editedAt diff } } }
  }
}
"""


def previous_body(edits):
    """The newest description in the edit history (newest first) that holds no generated part, or None."""
    for edit in edits:
        diff = edit.get("diff")
        if diff is not None and START not in diff:
            return diff
    return None


def restore(repo, number, token):
    """Puts back the description written before the generated one; returns True when it changed."""
    owner, name = repo.split("/", 1)
    data = request("graphql", token, {"query": EDITS_QUERY, "variables": {"owner": owner, "name": name, "number": number}}, "POST")
    edits = data["data"]["repository"]["pullRequest"]["userContentEdits"]["nodes"]
    edits.sort(key=lambda edit: edit["editedAt"], reverse=True)
    body = previous_body(edits)
    if body is None:
        return False

    request(f"repos/{repo}/pulls/{number}", token, {"body": body}, "PATCH")
    return True

#endregion


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    commands = parser.add_subparsers(dest="command", required=True)
    one = commands.add_parser("update")
    one.add_argument("--repo", required=True)
    one.add_argument("--pr", type=int, required=True)
    many = commands.add_parser("sweep")
    many.add_argument("--owner", required=True)
    many.add_argument("--exclude", action="append", default=[])
    back = commands.add_parser("restore")
    back.add_argument("--repo", required=True)
    back.add_argument("--pr", type=int, required=True)
    args = parser.parse_args(argv)

    token = os.environ["GH_TOKEN"]
    if args.command == "restore":
        print("Restored" if restore(args.repo, args.pr, token) else "Nothing to restore")
        return 0
    if args.command == "update":
        print("Updated" if update(args.repo, args.pr, token) else "Unchanged")
        return 0
    return 1 if sweep(args.owner, token, set(args.exclude)) else 0


if __name__ == "__main__":
    sys.exit(main())
