import unittest

from scripts import promotion_body as pb

HEADER = ('<!-- claude-projects-attribution: {"github_login":"TheIvoryDisaster"} -->\n'
          '_Requested by **Matthew** · [project thread](https://claude.ai/code/project/x?thread=y)_')


def commit(sha, message, parents=1):
    return {"sha": sha * 40 if len(sha) == 1 else sha, "commit": {"message": message}, "parents": [{}] * parents}


class GroupingTests(unittest.TestCase):
    def test_merge_commits_are_left_out(self):
        commits = [commit("a", "Add the soak timer"), commit("b", "Merge pull request #5 from x/y\n\nAdd the soak timer", 2)]
        groups = pb.group_commits(commits)
        self.assertEqual([g[0] for g in groups], ["Add the soak timer"])

    def test_commits_with_one_subject_share_a_bullet_in_first_seen_order(self):
        commits = [commit("a", "Fix the hauler"), commit("b", "Bump to 0.3.0"), commit("c", "Fix the hauler")]
        groups = pb.group_commits(commits)
        self.assertEqual([(g[0], g[1]) for g in groups], [("Fix the hauler", ["aaaaaaa", "ccccccc"]), ("Bump to 0.3.0", ["bbbbbbb"])])

    def test_trailers_are_dropped_and_identical_bodies_listed_once(self):
        message = "Fix the hauler\n\nIt walked to the wrong shelf.\n\nCo-Authored-By: Someone <x@y>\nClaude-Session: https://z"
        groups = pb.group_commits([commit("a", message), commit("b", message)])
        self.assertEqual(groups[0][2], ["It walked to the wrong shelf."])

    def test_a_body_that_is_only_trailers_is_empty(self):
        subject, body = pb.split_message("Fix it\n\nSigned-off-by: A <a@b>\n")
        self.assertEqual((subject, body), ("Fix it", ""))


class BodyTests(unittest.TestCase):
    def test_first_run_keeps_only_the_attribution_lines_on_top(self):
        existing = HEADER + "\n\nPromote beta to main.\n\n- old hand-written list"
        body = pb.build_body(existing, [commit("a", "Add the soak timer")])
        self.assertTrue(body.startswith(HEADER + "\n\n" + pb.START))
        self.assertNotIn("hand-written", body)
        self.assertIn("- Add the soak timer (`aaaaaaa`)", body)

    def test_later_runs_keep_text_outside_the_markers(self):
        first = pb.build_body(HEADER, [commit("a", "One")]) + "\n\nNeeds the bypass."
        second = pb.build_body(first, [commit("a", "One"), commit("b", "Two")])
        self.assertTrue(second.startswith(HEADER))
        self.assertTrue(second.endswith("\n\nNeeds the bypass."))
        self.assertIn("- Two (`bbbbbbb`)", second)
        self.assertEqual(second.count(pb.START), 1)

    def test_rebuilding_from_the_same_commits_changes_nothing(self):
        commits = [commit("a", "One\n\nWhy it matters."), commit("m", "Merge branch beta", 2)]
        body = pb.build_body(HEADER, commits)
        self.assertEqual(pb.build_body(body, commits), body)

    def test_no_header_and_empty_body(self):
        body = pb.build_body(None, [commit("a", "One")])
        self.assertTrue(body.startswith(pb.START))

    def test_bodies_are_indented_under_their_bullet(self):
        body = pb.build_body("", [commit("a", "One\n\nFirst line.\n\nSecond paragraph.")])
        self.assertIn("- One (`aaaaaaa`)\n\n  First line.\n\n  Second paragraph.", body)

    def test_mentions_notify_nobody_but_emails_stay(self):
        body = pb.build_body("", [commit("a", "Thank @someone\n\nMail a@b.org")])
        self.assertIn("Thank `@someone`", body)
        self.assertIn("a@b.org", body)

    def test_merge_count_and_commit_limit_are_stated(self):
        body = pb.build_body("", [commit("a", "One"), commit("m", "Merge", 2)], total=300)
        self.assertIn("leaving out 1 merge commit.", body)
        self.assertIn("first 250 of the 300 commits", body)

    def test_oversized_bodies_fall_back_to_subjects(self):
        huge = "x" * (pb.MAX_LENGTH + 10)
        body = pb.build_body(HEADER, [commit("a", "One\n\n" + huge)])
        self.assertLessEqual(len(body), pb.MAX_LENGTH)
        self.assertIn("Commit bodies are left out", body)
        self.assertTrue(body.endswith(pb.END))


class RestoreTests(unittest.TestCase):
    def test_the_newest_edit_without_a_generated_part_is_put_back(self):
        edits = [{"editedAt": "3", "diff": "x\n" + pb.START + "\n" + pb.END},
                 {"editedAt": "2", "diff": "Hand-written, second draft"},
                 {"editedAt": "1", "diff": "Hand-written, first draft"}]
        self.assertEqual(pb.previous_body(edits), "Hand-written, second draft")

    def test_nothing_to_put_back_when_every_edit_is_generated(self):
        self.assertIsNone(pb.previous_body([{"editedAt": "1", "diff": pb.START + pb.END}, {"editedAt": "0", "diff": None}]))


if __name__ == "__main__":
    unittest.main()
