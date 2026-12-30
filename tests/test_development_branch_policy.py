import unittest
from scripts.development_branch_policy import policies
from scripts.migrate_branch_ci import migrate_ci, WorkflowLoader
import yaml


class DevelopmentPolicyTests(unittest.TestCase):
    def test_development_and_production_are_separate(self):
        safety, beta, stable, production = policies(['Release readiness'], 20828147, approvals=1)
        self.assertEqual(safety['rules'][-1]['parameters']['required_status_checks'],
                         [{'context': 'Development readiness', 'integration_id': 15368}])
        self.assertEqual(beta['rules'][0]['parameters']['required_approving_review_count'], 0)
        self.assertEqual(stable['rules'][0]['parameters']['required_approving_review_count'], 1)
        self.assertFalse(stable['rules'][0]['parameters']['require_code_owner_review'])
        self.assertEqual(production['conditions']['ref_name']['include'], ['refs/heads/release'])
        for policy in (safety, beta, production):
            self.assertEqual(policy['bypass_actors'], [])
        self.assertEqual(stable['bypass_actors'], [{'actor_type': 'Team', 'actor_id': 20828147, 'bypass_mode': 'pull_request'}])

    def test_main_and_release_need_no_approval_without_codeowners(self):
        stable = policies(['Release readiness'], 20828147)[2]
        self.assertEqual(stable['conditions']['ref_name']['include'], ['refs/heads/main', 'refs/heads/release'])
        self.assertEqual(stable['rules'][0]['parameters']['required_approving_review_count'], 0)
        self.assertEqual(stable['bypass_actors'], [{'actor_type': 'Team', 'actor_id': 20828147, 'bypass_mode': 'pull_request'}])

    def test_non_compatibility_checks_remain_required(self):
        safety = policies(['build / build', 'CodeQL', 'Release readiness'], 20828147)[0]
        self.assertEqual([c['context'] for c in safety['rules'][-1]['parameters']['required_status_checks']],
                         ['build / build', 'CodeQL', 'Development readiness'])

    def test_migration_preserves_builds_and_diagnostic(self):
        source = '''name: CI
on:
  pull_request:
    branches: [beta]
jobs:
  build:
    runs-on: ubuntu-latest
    steps: [{run: make}]
  engine-references:
    runs-on: ubuntu-latest
    steps: [{run: tools/refcheck.sh}]
  release-readiness:
    needs: [build, engine-references]
'''
        result = yaml.load(migrate_ci(source, 'a' * 40), Loader=WorkflowLoader)
        jobs = result['jobs']
        self.assertEqual(jobs['development-readiness']['needs'], ['build'])
        self.assertIn('engine-references', jobs)
        self.assertEqual(jobs['release-readiness']['needs'], ['development-readiness', 'upstream-compatibility'])
        self.assertEqual(result['on']['pull_request']['branches'], ['beta', 'main', 'release'])
        self.assertEqual(jobs['build']['steps'], [{'run': 'make'}])

    def test_workflow_booleans_keep_their_types(self):
        value = yaml.load('on: {push: null}\nconcurrency: {cancel-in-progress: true}\n', Loader=WorkflowLoader)
        self.assertIn('on', value)
        self.assertIs(value['concurrency']['cancel-in-progress'], True)

    def test_required_skips_fail_and_beta_ignores_upstream(self):
        from scripts.migrate_branch_ci import aggregate
        script = aggregate('Release readiness', [], True)['steps'][0]['run'].split('\n', 1)[1].rsplit('PYCODE', 1)[0]
        import os
        import json
        from unittest.mock import patch
        for target, dev, upstream, succeeds in [
            ('beta', 'success', 'failure', True),
            ('main', 'success', 'cancelled', True),
            ('release', 'success', 'failure', False),
            ('release', 'success', 'skipped', False),
            ('beta', 'skipped', 'success', False),
            ('release', 'success', 'success', True),
        ]:
            with self.subTest(target=target, dev=dev, upstream=upstream):
                values = {'development-readiness': {'result': dev}, 'upstream-compatibility': {'result': upstream}}
                with patch.dict(os.environ, {'TARGET': target, 'RESULTS': json.dumps(values)}):
                    if succeeds:
                        exec(script, {})
                    else:
                        with self.assertRaises(SystemExit):
                            exec(script, {})


class DirectPushTeamTests(unittest.TestCase):
    def test_push_team_bypasses_beta_and_main_rules_only_where_named(self):
        from scripts.development_branch_policy import push_bypass
        safety, beta, stable, production = policies(['Release readiness'], 20828147, push_team_id=555)
        pusher = push_bypass(555)
        self.assertEqual(pusher['bypass_mode'], 'always')
        self.assertEqual(safety['bypass_actors'], [pusher])
        self.assertEqual(beta['bypass_actors'], [pusher])
        self.assertEqual(stable['bypass_actors'], [{'actor_type': 'Team', 'actor_id': 20828147, 'bypass_mode': 'pull_request'}, pusher])
        self.assertEqual(production['bypass_actors'], [])
        for policy in policies(['Release readiness'], 20828147)[:2]:
            self.assertEqual(policy['bypass_actors'], [])

    def test_missing_or_reserved_team_is_skipped_not_fatal(self):
        from scripts.development_branch_policy import push_teams
        from scripts.github_errors import GitHubFailure
        teams = {'orgs/Meitou-Modding-Ecosystem/teams/pushers': {'id': 555},
                 'orgs/Meitou-Modding-Ecosystem/teams/release-debugger': {'id': 20828147}}
        def api(path):
            if path not in teams:
                raise GitHubFailure(404)
            return teams[path]
        plan = {'direct_push_teams': {'O/A': 'pushers', 'O/B': 'gone', 'O/C': 'release-debugger'}}
        self.assertEqual(push_teams(api, plan), ({'O/A': 555}, ['O/B', 'O/C']))
        self.assertEqual(push_teams(api, {}), ({}, []))

    def test_read_back_ignores_bypass_order(self):
        from scripts.development_branch_policy import validate_policy
        wanted = policies(['CI'], 20828147, push_team_id=555)[2]
        actual = dict(wanted, bypass_actors=list(reversed(wanted['bypass_actors'])))
        validate_policy(actual, wanted)
        with self.assertRaises(ValueError):
            validate_policy(dict(wanted, bypass_actors=wanted['bypass_actors'][:1]), wanted)

    def test_plan_names_only_the_wiki(self):
        import json
        plan = json.load(open('backlog/releases.json'))
        self.assertEqual(list(plan['direct_push_teams']), ['Meitou-Modding-Ecosystem/Kenshi-Wiki'])
