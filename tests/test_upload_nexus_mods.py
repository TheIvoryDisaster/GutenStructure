import re
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parent.parent
WORKFLOW = ROOT / '.github' / 'workflows' / 'upload-nexus-mods.yml'


def load():
    return yaml.safe_load(WORKFLOW.read_text())


class UploadNexusModsTests(unittest.TestCase):
    def test_key_comes_only_from_the_nexus_mods_environment(self):
        """The key is an environment secret, so the environment's branch rules keep it to release runs; callers pass no secrets."""
        workflow = load()
        call = workflow[True]['workflow_call']
        self.assertNotIn('secrets', call)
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
        self.assertNotIn('secrets', caller)
        inputs = load()[True]['workflow_call']['inputs']
        required = {name for name, spec in inputs.items() if spec.get('required')}
        self.assertTrue(required <= set(caller['with']))
        self.assertTrue(set(caller['with']) <= set(inputs))


if __name__ == '__main__':
    unittest.main()
