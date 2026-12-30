"""Removes Claude attribution from the descriptions of pull requests opened by one author (docs/strip-attribution.md).

Removed wherever they stand: Co-Authored-By lines naming Claude or Anthropic, Claude-Session lines, "Generated with/by Claude Code"
lines (with the rule above a footer), claude.ai session links, "Requested by" lines and claude.ai project thread links. The hidden
attribution comment stays. Only descriptions that change are written.

    run --owner NAME [--owner NAME ...] [--repo OWNER/NAME ...] --author LOGIN [--since HOURS] [--apply]

Without --since every pull request is read; with it, only those updated in the last HOURS hours. Without --apply it lists what it would
change. GH_TOKEN must reach the repositories and may edit their pull requests.
"""
import argparse
import datetime
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request

API = "https://api.github.com/"
LINE = re.compile(
    r"^\s*(?:[*-]\s+)?(?:"
    r"Co-Authored-By:.*(?:claude|anthropic)"
    r"|Claude-Session:"
    r"|(?:\W+\s*)?_?Generated (?:with|by) \[?Claude Code"
    r"|<?https://claude\.ai/code/session_\S*>?\s*$"
    r"|_Requested by .*_\s*$"
    r")"
    r"|claude\.ai/code/project",
    re.IGNORECASE,
)
RULE = re.compile(r"^\s*(?:-{3,}|\*{3,}|_{3,})\s*$")


#region Text

def strip(body):
    """The description without Claude attribution, or the same text when it has none."""
    text = (body or "").replace("\r\n", "\n")
    lines = text.split("\n")
    kept = []
    for line in lines:
        if not LINE.search(line):
            kept.append(line)
            continue

        drop_rule(kept)
    if len(kept) == len(lines):
        return body or ""

    tidy = re.sub(r"\n{3,}", "\n\n", "\n".join(kept)).strip("\n")
    return tidy + "\n" if tidy else ""


def drop_rule(kept):
    """Drops a horizontal rule (and the blank lines after it) that stood right above a removed footer line."""
    end = len(kept)
    while end and not kept[end - 1].strip():
        end -= 1
    if end and RULE.match(kept[end - 1]):
        del kept[end - 1:]

#endregion


#region GitHub

def request(method, path, body=None):
    """One API call with GH_TOKEN; returns the decoded JSON."""
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(API + path, data=data, method=method)
    req.add_header("Authorization", "Bearer " + os.environ["GH_TOKEN"])
    req.add_header("Accept", "application/vnd.github+json")
    req.add_header("X-GitHub-Api-Version", "2022-11-28")
    with urllib.request.urlopen(req) as response:
        return json.loads(response.read() or b"null")


def repositories(owner):
    """The full names of the owner's repositories the token can list (an org's, else a user's)."""
    names = []
    for kind in ("orgs", "users"):
        try:
            page = 1
            while True:
                batch = request("GET", f"{kind}/{owner}/repos?per_page=100&type=all&page={page}")
                names += [repo["full_name"] for repo in batch if not repo.get("archived")]
                if len(batch) < 100:
                    return names
                page += 1
        except urllib.error.HTTPError as error:
            if error.code != 404:
                raise
    return names


def pulls(repo, author, since):
    """The repository's pull requests by the author, newest updated first, stopping past `since` when it is set."""
    page = 1
    while True:
        batch = request("GET", f"repos/{repo}/pulls?state=all&sort=updated&direction=desc&per_page=100&page={page}")
        for pr in batch:
            if since and pr["updated_at"] < since:
                return
            if pr["user"]["login"].lower() == author.lower():
                yield pr
        if len(batch) < 100:
            return
        page += 1


def clean_repo(repo, author, since, apply):
    """Strips every matching description in one repository; returns how many changed."""
    changed = 0
    for pr in pulls(repo, author, since):
        body = pr.get("body") or ""
        new = strip(body)
        if new == body:
            continue

        changed += 1
        print(f"{repo}#{pr['number']} ({pr['state']})", flush=True)
        if apply:
            request("PATCH", f"repos/{repo}/pulls/{pr['number']}", {"body": new})
            time.sleep(0.5)
    return changed

#endregion


def main(argv=None):
    """Command line entry point."""
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["run"])
    parser.add_argument("--owner", action="append", default=[])
    parser.add_argument("--repo", action="append", default=[])
    parser.add_argument("--author", required=True)
    parser.add_argument("--since", type=float)
    parser.add_argument("--apply", action="store_true")
    args = parser.parse_args(argv)

    since = None
    if args.since:
        moment = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(hours=args.since)
        since = moment.strftime("%Y-%m-%dT%H:%M:%SZ")

    repos = list(args.repo)
    for owner in args.owner:
        repos += repositories(owner)

    total, failed = 0, []
    for repo in dict.fromkeys(repos):
        try:
            total += clean_repo(repo, args.author, since, args.apply)
        except urllib.error.HTTPError as error:
            failed.append(f"{repo} ({error.code})")
    print(f"{'Changed' if args.apply else 'Would change'} {total} description(s).")
    for repo in failed:
        print(f"::warning::Not reached: {repo}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
