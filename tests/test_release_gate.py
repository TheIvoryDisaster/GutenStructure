import unittest
from scripts.release_gate import check, validate_rules, needs_approval, MissingResource


class ReleaseGateTests(unittest.TestCase):
    def rule(self, count=2, owner=True):
        return {"type": "pull_request", "ruleset_id": 1,
                "parameters": {"required_approving_review_count": count, "require_code_owner_review": owner}}

    def test_requires_one_approval_code_owner_or_not(self):
        good = lambda _: {"enforcement": "active", "bypass_actors": []}
        validate_rules([self.rule()], good)
        validate_rules([self.rule(1)], good)
        validate_rules([self.rule(1, owner=False)], good)
        for rules in [[], [self.rule(0)]]:
            with self.assertRaises(RuntimeError):
                validate_rules(rules, good)

    def test_repository_without_codeowners_needs_only_an_enforced_pr(self):
        good = lambda _: {"enforcement": "active", "bypass_actors": []}
        validate_rules([self.rule(0, owner=False)], good, approvals=0)
        with self.assertRaises(RuntimeError):
            validate_rules([], good, approvals=0)
        with self.assertRaises(RuntimeError):
            validate_rules([self.rule(0)], lambda _: {"enforcement": "active", "bypass_actors": [{"actor_type": "RepositoryRole"}]},
                           approvals=0)

    def test_stable_rule_allows_only_the_release_team_bypass(self):
        team = {"actor_type": "Team", "actor_id": 20828147, "bypass_mode": "pull_request"}
        stable = lambda bypass: (lambda _: {"name": "Meitou main and release approval", "enforcement": "active", "bypass_actors": bypass})
        validate_rules([self.rule(1)], stable([team]), repository="Meitou-Modding-Ecosystem/RivalryCore")
        with self.assertRaises(RuntimeError):
            validate_rules([self.rule(1)], stable([dict(team, actor_id=1)]), repository="Meitou-Modding-Ecosystem/RivalryCore")

    def test_disabled_rules_and_bypass_are_rejected(self):
        for detail in [{"enforcement": "evaluate", "bypass_actors": []},
                       {"enforcement": "active", "bypass_actors": [{"actor_type": "RepositoryRole"}]}]:
            with self.assertRaises(RuntimeError):
                validate_rules([self.rule()], lambda _: detail)

    def test_bypass_list_hidden_from_workflow_token_is_accepted(self):
        validate_rules([self.rule()], lambda _: {"enforcement": "active", "current_user_can_bypass": "never"})

    def test_bypassing_workflow_token_is_rejected(self):
        with self.assertRaises(RuntimeError):
            validate_rules([self.rule()], lambda _: {"enforcement": "active", "current_user_can_bypass": "always"})

    def test_other_branches_and_old_release_commits_are_rejected(self):
        repository = "Meitou-Modding-Ecosystem/MeitouClientSandbox"
        def api(path):
            if path.endswith("MeitouClientSandbox"):
                return {"owner": {"id": 357134506}}
            return {"commit": {"sha": "approved"}}
        with self.assertRaises(RuntimeError):
            check(api, repository, "refs/heads/fork", "approved")
        with self.assertRaises(RuntimeError):
            check(api, repository, "refs/tags/v1", "old")

    def test_unrelated_repository_is_never_queried(self):
        def api(path):
            raise AssertionError("No request should be made")
        with self.assertRaises(RuntimeError):
            check(api, "other-owner/repository", "refs/heads/release", "sha")


if __name__ == "__main__":
    unittest.main()


class FutureRepositoryGateTests(unittest.TestCase):
    repository = "Meitou-Modding-Ecosystem/NewMod"

    def api(self, owners, count, owner_id=357134506):
        """A repository whose release branch has CODEOWNERS when <owners>, and whose release rule asks <count> approvals."""
        rule = {"type": "pull_request", "ruleset_id": 1, "parameters": {"required_approving_review_count": count}}
        def api(path):
            if path == "repos/" + self.repository:
                return {"owner": {"id": owner_id}, "default_branch": "beta"}
            if "/rules/branches/" in path:
                return [rule]
            if "/branches/" in path:
                return {"commit": {"sha": "approved"}}
            if "/contents/" in path:
                if owners and "ref=release" in path and ".github/" in path:
                    return {"content": ""}
                raise MissingResource(path)
            return {"enforcement": "active", "bypass_actors": []}
        return api

    def test_codeowners_marks_a_repository_that_needs_one_approval(self):
        check(self.api(True, 1), self.repository, "refs/heads/release", "approved")
        with self.assertRaises(RuntimeError):
            check(self.api(True, 0), self.repository, "refs/heads/release", "approved")

    def test_repository_without_codeowners_releases_with_no_approval(self):
        check(self.api(False, 0), self.repository, "refs/heads/release", "approved")

    def test_owner_identity_is_immutable(self):
        with self.assertRaises(RuntimeError):
            check(self.api(False, 0, owner_id=1), self.repository, "refs/heads/release", "approved")

    def test_marker_is_read_from_release_then_the_default_branch(self):
        seen = []
        def fetch(path):
            seen.append(path)
            if path.endswith("/branches/release"):
                return None
            return {} if path.endswith("CODEOWNERS?ref=master") else None
        self.assertTrue(needs_approval(fetch, "Meitou-Modding-Ecosystem/X", "master"))
        self.assertFalse(needs_approval(lambda path: {} if path.endswith("/branches/release") else None,
                                        "Meitou-Modding-Ecosystem/X", "master"))


class PersonalGateExceptionTests(unittest.TestCase):
    def test_zero_review_rule_only_passes_for_personal_exception(self):
        rule = {"type": "pull_request", "ruleset_id": 1,
                "parameters": {"required_approving_review_count": 0, "require_code_owner_review": False}}
        details = lambda _: {"enforcement": "active", "bypass_actors": []}
        validate_rules([rule], details, personal=True)
        with self.assertRaises(RuntimeError):
            validate_rules([rule], details)
        with self.assertRaises(RuntimeError):
            validate_rules([rule], lambda _: {"enforcement": "active", "bypass_actors": [{"actor_type": "RepositoryRole"}]}, personal=True)
