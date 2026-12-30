import re
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parent.parent
WORKFLOW = ROOT / '.github' / 'workflows' / 'upload-nexus-mods.yml'


def load():
    return yaml.safe_load(WORKFLOW.read_text())


class UploadNexusModsTests(unittest.TestCase):
    def test_key_comes_from_the_nexus_mods_environment(self):
        """The key is an environment secret, so the environment's branch rules keep it to release runs. A reusable workflow sees only
        the secrets its caller names, environment secrets included, so the one key is declared (optional) and nothing else."""
        workflow = load()
        call = workflow[True]['workflow_call']
        self.assertEqual(set(call['secrets']), {'NEXUS_API_KEY'})
        self.assertFalse(call['secrets']['NEXUS_API_KEY'].get('required', False))
        self.assertEqual(workflow['jobs']['upload']['environment'], 'nexus-mods')

    def test_missing_key_uploads_nothing(self):
        """Every step after the key check runs only when the key is there, so a repository without one passes doing nothing."""
        steps = load()['jobs']['upload']['steps']
        self.assertEqual(steps[0]['id'], 'key')
        for step in steps[1:]:
            self.assertEqual(step.get('if'), "steps.key.outputs.present == 'true'", step['name'])

    def test_actions_are_pinned_to_commits(self):
        for uses in re.findall(r'uses:\s*(\S+)', WORKFLOW.read_text()):
            self.assertRegex(uses, r'@[0-9a-f]{40}$')

    def test_read_only_token(self):
        workflow = load()
        self.assertEqual(workflow['permissions'], {'contents': 'read'})
        self.assertEqual(workflow['jobs']['upload']['permissions'], {'contents': 'read'})

    def test_docs_caller_matches_the_inputs(self):
        """The caller job in docs/nexus-mods.md passes exactly the workflow's inputs."""
        docs = (ROOT / 'docs' / 'nexus-mods.md').read_text()
        block = re.search(r'```yaml\n(.*?)```', docs, re.S).group(1)
        caller = yaml.safe_load(block)['nexus']
        self.assertEqual(caller['secrets'], {'NEXUS_API_KEY': '${{ secrets.NEXUS_API_KEY }}'})
        inputs = load()[True]['workflow_call']['inputs']
        required = {name for name, spec in inputs.items() if spec.get('required')}
        self.assertTrue(required <= set(caller['with']))
        self.assertTrue(set(caller['with']) <= set(inputs))


    def test_key_steps_read_the_declared_secret(self):
        """Every use of a secret in the job is the declared key."""
        self.assertEqual(set(re.findall(r'secrets\.(\w+)', WORKFLOW.read_text().split('jobs:', 1)[1])), {'NEXUS_API_KEY'})

    def test_no_expressions_in_reusable_descriptions(self):
        """GitHub evaluates ${{ }} in a workflow_call description and refuses the whole called workflow (no job runs) when it
        names a context that is not allowed there, such as secrets."""
        for path in sorted((ROOT / '.github' / 'workflows').glob('*.yml')):
            call = (yaml.safe_load(path.read_text()).get(True) or {})
            call = call.get('workflow_call') if isinstance(call, dict) else None
            if not isinstance(call, dict):
                continue
            for kind in ('inputs', 'secrets', 'outputs'):
                for name, spec in (call.get(kind) or {}).items():
                    self.assertNotIn('${{', str((spec or {}).get('description', '')), f'{path.name} {kind}.{name}')


if __name__ == '__main__':
    unittest.main()
