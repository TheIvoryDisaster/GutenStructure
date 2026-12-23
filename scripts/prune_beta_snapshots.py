"""Deletes old beta snapshot prereleases across an organization's repositories (docs/beta-snapshots.md).

Every push to a mod's beta publishes an immutable snapshot prerelease <slug>-<version>-beta.<commit> (package-meitou-mod.yml), and
engine-update merges into beta every few hours, so they pile up. This deletes them, release and tag, keeping the newest --keep of each slug
(none by default) and the newest --keep-locked of a slug that some lock pins (a framework: framework-update takes its newest snapshot as the
beta channel's candidate). It never touches production releases (<slug>-v<version>), the rolling <slug>-beta prerelease, drafts, or a
snapshot that a meitou.lock.json pins on the default branch, beta, main, release or an open pull request's head of any repository scanned.

    python3 scripts/prune_beta_snapshots.py --owner ORG [--keep 0] [--keep-locked 1] [--apply] [--exclude NAME]

Dry run unless --apply. GH_TOKEN needs contents: write on the repositories to delete (read is enough for a dry run).
"""
import argparse
import base64
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.github.com/"
SNAPSHOT_TAG = re.compile(r"^(?P<slug>.+)-(?P<version>\d+\.\d+\.\d+)-beta\.(?P<commit>[0-9a-f]{7,40})$")
PRODUCTION_TAG = re.compile(r"^(?P<slug>.+)-v(?P<version>\d+\.\d+\.\d+)$")
LOCK_FILE = "meitou.lock.json"
LOCK_BRANCHES = ("beta", "main", "release")
# Seconds between deletions (two write requests each): stays under GitHub's limit of about 80 content-changing requests a minute.
PAUSE = 1.6
# Attempts per request, and the seconds before the first retry (doubled, then tripled) when the connection drops.
RETRIES = 3
RETRY_PAUSE = 5


#region Plan

def snapshot_slug(tag):
    """The slug of a beta snapshot tag, or None for any other tag (production, rolling beta, anything else)."""
    match = SNAPSHOT_TAG.match(tag)
    return match.group("slug") if match else None


def locked_slugs(pinned):
    """(repo, slug) of every framework a lock pins, by a beta snapshot or a production release: the slugs framework-update reads."""
    slugs = set()
    for repo, tag in pinned:
        match = SNAPSHOT_TAG.match(tag) or PRODUCTION_TAG.match(tag)
        if match:
            slugs.add((repo, match.group("slug")))
    return slugs


def pinned_tags(lock_text):
    """(repo, tag) pairs a meitou.lock.json pins. A file that isn't a lock pins nothing."""
    try:
        lock = json.loads(lock_text)
    except ValueError:
        return set()
    if not isinstance(lock, dict):
        return set()
    pins = set()
    for framework in lock.get("frameworks") or ():
        if isinstance(framework, dict) and framework.get("repo") and framework.get("tag"):
            pins.add((framework["repo"].lower(), framework["tag"]))
    return pins


def plan(repo, releases, pinned, keep, keep_locked=1):
    """
    The snapshot releases of one repository to delete: per slug, all but the newest keep (keep_locked for a slug some lock pins), never a
    pinned one. Only published prereleases with a snapshot tag count; pinned snapshots still take a place among the newest.
    """
    locked = locked_slugs(pinned)
    by_slug = {}
    for release in releases:
        if release.get("draft") or not release.get("prerelease"):
            continue
        slug = snapshot_slug(release["tag_name"])
        if slug is not None:
            by_slug.setdefault(slug, []).append(release)

    doomed = []
    for slug in sorted(by_slug):
        newest_first = sorted(by_slug[slug], key=lambda r: r.get("published_at") or r.get("created_at") or "", reverse=True)
        kept = max(keep, keep_locked) if (repo.lower(), slug) in locked else keep
        for release in newest_first[kept:]:
            if (repo.lower(), release["tag_name"]) not in pinned:
                doomed.append(release)
    return doomed

#endregion


#region GitHub

def request(path, token, method=None):
    """Sends one REST request and returns the decoded response (None for an empty one)."""
    headers = {"Accept": "application/vnd.github+json", "User-Agent": "gutenstructure-prune-beta-snapshots"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(API + path, headers=headers, method=method)
    for attempt in range(RETRIES):
        try:
            with urllib.request.urlopen(req, timeout=60) as response:
                data = response.read()
                return json.loads(data) if data else None
        except urllib.error.HTTPError:
            raise
        except OSError:
            # A dropped connection (GitHub closes some mid-run): wait and send it again.
            if attempt == RETRIES - 1:
                raise
            time.sleep(RETRY_PAUSE * (attempt + 1))


def delete(path, token):
    """Deletes one release or tag ref; one already gone (a retried deletion went through after all) counts as deleted."""
    try:
        request(path, token, "DELETE")
    except urllib.error.HTTPError as error:
        if error.code != 404:
            raise


def paged(path, token):
    """Every item of a paginated list, 100 per page."""
    items, page = [], 1
    while True:
        separator = "&" if "?" in path else "?"
        batch = request(f"{path}{separator}per_page=100&page={page}", token)
        items.extend(batch)
        if len(batch) < 100:
            return items
        page += 1


def read_lock(repo, ref, token):
    """The text of meitou.lock.json at ref, or None when the branch or the file is missing."""
    try:
        content = request(f"repos/{repo}/contents/{LOCK_FILE}?ref={urllib.parse.quote(ref, safe='')}", token)
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return None
        raise
    if not isinstance(content, dict) or content.get("encoding") != "base64":
        return None
    return base64.b64decode(content["content"]).decode("utf-8", "replace")


def repo_pins(repo, token):
    """What one repository's locks pin, on its default branch, beta, main, release and every open pull request's head."""
    refs = {repo["default_branch"], *LOCK_BRANCHES}
    refs.update(pull["head"]["sha"] for pull in paged(f"repos/{repo['full_name']}/pulls?state=open", token))
    pins = set()
    for ref in sorted(refs):
        text = read_lock(repo["full_name"], ref, token)
        if text is not None:
            pins |= pinned_tags(text)
    return pins


def prune(owner, token, keep, keep_locked, apply, exclude):
    """Plans (and with apply, carries out) the deletions; returns the number of failures."""
    repos = [r for r in paged(f"orgs/{owner}/repos?type=all", token) if not r["archived"] and r["name"] not in exclude]
    # Pins are gathered from every repository first: a lock in one repository protects a snapshot in another.
    pinned = set()
    for repo in repos:
        pinned |= repo_pins(repo, token)
    for repo, tag in sorted(pinned):
        print(f"Pinned: {repo} {tag}")

    failures = total = deleted = 0
    for repo in repos:
        name = repo["full_name"]
        doomed = plan(name, paged(f"repos/{name}/releases", token), pinned, keep, keep_locked)
        if not doomed:
            continue
        total += len(doomed)
        print(f"{name}: {'deleting' if apply else 'would delete'} {len(doomed)} snapshot(s)")
        for release in doomed:
            tag = release["tag_name"]
            if not apply:
                print(f"  {tag}")
                continue
            try:
                delete(f"repos/{name}/releases/{release['id']}", token)
                delete(f"repos/{name}/git/refs/tags/{urllib.parse.quote(tag, safe='')}", token)
                print(f"  deleted {tag}")
                deleted += 1
                time.sleep(PAUSE)
            except urllib.error.HTTPError as error:
                if error.code == 401:
                    # The App token lasts an hour: stop here, the next run goes on where this one ended.
                    print(f"::warning::The token expired after {deleted} deletion(s); the next run deletes the rest.")
                    return failures + 1
                failures += 1
                print(f"::warning::{name} {tag}: {error}")
            except OSError as error:
                failures += 1
                print(f"::warning::{name} {tag}: {error}")
    print(f"{'Deleted' if apply else 'Would delete'} {total - failures} snapshot(s) in total; kept the newest {keep} per slug, {keep_locked} per locked framework, and every pinned one.")
    return failures

#endregion


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    parser.add_argument("--owner", required=True)
    parser.add_argument("--keep", type=int, default=0, help="snapshots kept per slug")
    parser.add_argument("--keep-locked", type=int, default=1, help="snapshots kept per slug that a lock pins")
    parser.add_argument("--apply", action="store_true", help="delete; without it only lists what would go")
    parser.add_argument("--exclude", action="append", default=[])
    args = parser.parse_args(argv)
    if args.keep < 0:
        parser.error("--keep must be 0 or more")
    if args.keep_locked < 1:
        parser.error("--keep-locked must be at least 1: a framework's newest snapshot is the beta channel's candidate")

    token = os.environ.get("GH_TOKEN", "")
    return 1 if prune(args.owner, token, args.keep, args.keep_locked, args.apply, set(args.exclude)) else 0


if __name__ == "__main__":
    sys.exit(main())
