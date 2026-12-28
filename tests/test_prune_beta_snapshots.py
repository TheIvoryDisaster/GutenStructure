import http.client
import io
import json
import urllib.error
import unittest

from scripts import prune_beta_snapshots as pbs

REPO = "Meitou-Modding-Ecosystem/AnimalBehaviors"


def release(tag, published, prerelease=True, draft=False):
    return {"id": hash(tag), "tag_name": tag, "published_at": published, "prerelease": prerelease, "draft": draft}


def snapshots(slug, count, version="0.2.5"):
    """count snapshots of slug, published one day apart, oldest first."""
    return [release(f"{slug}-{version}-beta.{n:07x}", f"2026-12-{n + 1:02d}T00:00:00Z") for n in range(count)]


class TagTests(unittest.TestCase):
    def test_only_snapshot_tags_have_a_slug(self):
        self.assertEqual(pbs.snapshot_slug("animal-behaviors-0.2.5-beta.938af03"), "animal-behaviors")
        self.assertEqual(pbs.snapshot_slug("kenshi-races-batfolk-0.24.2-beta.1234567"), "kenshi-races-batfolk")
        self.assertIsNone(pbs.snapshot_slug("animal-behaviors-v0.2.5"))
        self.assertIsNone(pbs.snapshot_slug("animal-behaviors-beta"))


class LockTests(unittest.TestCase):
    def test_a_lock_pins_each_framework_by_repo_and_tag(self):
        lock = {"format": 1, "frameworks": [{"repo": REPO, "tag": "animal-behaviors-0.2.5-beta.938af03"}]}
        self.assertEqual(pbs.pinned_tags(json.dumps(lock)), {(REPO.lower(), "animal-behaviors-0.2.5-beta.938af03")})

    def test_a_broken_or_empty_lock_pins_nothing(self):
        self.assertEqual(pbs.pinned_tags("not json"), set())
        self.assertEqual(pbs.pinned_tags("[]"), set())
        self.assertEqual(pbs.pinned_tags('{"frameworks": [{"repo": "x"}]}'), set())


class PlanTests(unittest.TestCase):
    def test_keeps_the_newest_per_slug(self):
        doomed = pbs.plan(REPO, snapshots("animal-behaviors", 8), set(), 5)
        self.assertEqual([r["tag_name"] for r in doomed], [f"animal-behaviors-0.2.5-beta.{n:07x}" for n in (2, 1, 0)])

    def test_slugs_are_counted_apart(self):
        releases = snapshots("kenshi-races", 6) + snapshots("kenshi-races-batfolk", 3)
        doomed = pbs.plan(REPO, releases, set(), 5)
        self.assertEqual([r["tag_name"] for r in doomed], ["kenshi-races-0.2.5-beta.0000000"])

    def test_never_production_rolling_or_draft(self):
        releases = snapshots("storage", 1) + [
            release("storage-v0.1.42", "2026-11-01T00:00:00Z", prerelease=False),
            release("storage-beta", "2026-11-01T00:00:00Z"),
            release("storage-0.1.1-beta.abcdef0", "", draft=True),
        ]
        self.assertEqual(pbs.plan(REPO, releases, set(), 1), [])

    def test_a_pinned_snapshot_stays_however_old(self):
        pinned = {(REPO.lower(), "animal-behaviors-0.2.5-beta.0000000")}
        doomed = pbs.plan(REPO, snapshots("animal-behaviors", 4), pinned, 2)
        self.assertEqual([r["tag_name"] for r in doomed], ["animal-behaviors-0.2.5-beta.0000001"])

    def test_a_pin_of_another_repository_protects_nothing_here(self):
        pinned = {("someone/else", "animal-behaviors-0.2.5-beta.0000000")}
        self.assertEqual(len(pbs.plan(REPO, snapshots("animal-behaviors", 3), pinned, 2)), 1)

    def test_keep_none_deletes_every_unpinned_snapshot(self):
        self.assertEqual(len(pbs.plan(REPO, snapshots("storage", 4), set(), 0)), 4)

    def test_a_locked_framework_keeps_its_newest_for_framework_update(self):
        pinned = {(REPO.lower(), "animal-behaviors-0.2.5-beta.0000000")}
        doomed = pbs.plan(REPO, snapshots("animal-behaviors", 4) + snapshots("other", 2), pinned, 0)
        self.assertEqual(
            [r["tag_name"] for r in doomed],
            ["animal-behaviors-0.2.5-beta.0000002", "animal-behaviors-0.2.5-beta.0000001", "other-0.2.5-beta.0000001", "other-0.2.5-beta.0000000"],
        )

    def test_a_production_pin_marks_its_framework_too(self):
        pinned = {(REPO.lower(), "animal-behaviors-v0.2.4")}
        doomed = pbs.plan(REPO, snapshots("animal-behaviors", 3), pinned, 0)
        self.assertEqual([r["tag_name"] for r in doomed], [f"animal-behaviors-0.2.5-beta.{n:07x}" for n in (1, 0)])

    def test_keep_locked_below_one_is_refused(self):
        with self.assertRaises(SystemExit):
            pbs.main(["--owner", "x", "--keep-locked", "0"])
        with self.assertRaises(SystemExit):
            pbs.main(["--owner", "x", "--keep", "-1"])


class ExpiryTests(unittest.TestCase):
    def test_an_expired_token_stops_the_run(self):
        calls = []

        def request(path, token, method=None):
            if method == "DELETE":
                calls.append(path)
                raise urllib.error.HTTPError("u", 401, "Unauthorized", None, None)
            return None

        repos = [{"full_name": REPO, "name": "AnimalBehaviors", "archived": False, "default_branch": "beta"}]
        releases = snapshots("storage", 3)
        paged = lambda path, token: repos if path.startswith("orgs/") else releases if "releases" in path else []
        saved = pbs.request, pbs.paged
        pbs.request, pbs.paged = request, paged
        try:
            self.assertEqual(pbs.prune("o", "t", 0, 1, True, set()), 1)
        finally:
            pbs.request, pbs.paged = saved
        self.assertEqual(len(calls), 1)


class RequestTests(unittest.TestCase):
    def setUp(self):
        self.calls = 0
        self._urlopen, self._sleep = pbs.urllib.request.urlopen, pbs.time.sleep
        pbs.time.sleep = lambda seconds: None

    def tearDown(self):
        pbs.urllib.request.urlopen, pbs.time.sleep = self._urlopen, self._sleep

    def fail(self, error, then=None):
        def urlopen(req, timeout):
            self.calls += 1
            if then is None or self.calls == 1:
                raise error
            return then
        pbs.urllib.request.urlopen = urlopen

    def test_a_dropped_connection_is_retried(self):
        class Response(io.BytesIO):
            def __enter__(self):
                return self

        self.fail(http.client.RemoteDisconnected("closed"), Response(b"{}"))
        self.assertEqual(pbs.request("x", "t"), {})
        self.assertEqual(self.calls, 2)

    def test_a_connection_that_keeps_dropping_gives_up(self):
        self.fail(http.client.RemoteDisconnected("closed"))
        with self.assertRaises(OSError):
            pbs.request("x", "t")
        self.assertEqual(self.calls, pbs.RETRIES)

    def test_an_http_error_is_not_retried(self):
        self.fail(urllib.error.HTTPError("u", 500, "boom", None, None))
        with self.assertRaises(urllib.error.HTTPError):
            pbs.request("x", "t")
        self.assertEqual(self.calls, 1)

    def test_deleting_something_already_gone_succeeds(self):
        self.fail(urllib.error.HTTPError("u", 404, "gone", None, None))
        pbs.delete("x", "t")


if __name__ == "__main__":
    unittest.main()
