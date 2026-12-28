import unittest
from pathlib import Path

import yaml

WORKFLOWS = Path(__file__).resolve().parent.parent / '.github' / 'workflows'
TOKEN = '${{ secrets.framework-token }}'
BUILDERS = {
    'build-dotnet.yml': ['build'],
    'package-validation.yml': ['package'],
    'upstream-compatibility.yml': ['released-engine', 'upstream-source'],
    'package-meitou-mod.yml': ['package'],
    'engine-update.yml': ['check'],
    'meitou-compat.yml': ['check'],
}


def load(name):
    return yaml.safe_load((WORKFLOWS / name).read_text(encoding='utf-8'))


class PrivateFrameworkTests(unittest.TestCase):
    def test_every_builder_takes_an_optional_private_framework(self):
        for name in BUILDERS:
            with self.subTest(name):
                workflow = load(name)
                call = workflow.get(True, workflow.get('on'))['workflow_call']  # PyYAML reads a bare `on` key as True
                self.assertEqual(call['inputs']['framework-repository']['default'], '')
                self.assertEqual(call['inputs']['framework-project']['default'], '')
                self.assertFalse(call['secrets']['framework-token']['required'])

    def test_only_the_framework_checkout_gets_the_token_and_does_not_keep_it(self):
        for name, jobs in BUILDERS.items():
            for key, job in load(name)['jobs'].items():
                with self.subTest(name=name, job=key):
                    holders = [step for step in job.get('steps', []) if TOKEN in str(step)]
                    self.assertEqual(len(holders), 1 if key in jobs else 0)
                    for step in holders:
                        self.assertTrue(step['uses'].startswith('actions/checkout@'))
                        self.assertEqual(step['if'], "inputs.framework-repository != ''")
                        self.assertIs(step['with']['persist-credentials'], False)

    def test_the_framework_builds_on_the_mods_engine(self):
        """On its own engine submodule the build mixes two engines and the tests can't load one of them."""
        for name, jobs in BUILDERS.items():
            for key in jobs:
                with self.subTest(name=name, job=key):
                    runs = '\n'.join(step.get('run', '') for step in load(name)['jobs'][key]['steps'])
                    self.assertIn('MeitouEngineDir=$GITHUB_WORKSPACE/engine/', runs)

    def test_releasing_passes_the_framework_to_its_compatibility_check(self):
        job = load('package-meitou-mod.yml')['jobs']['production-compatibility']
        self.assertEqual(job['secrets'], {'framework-token': TOKEN})
        self.assertEqual(set(job['with']), {'framework-repository', 'framework-project'})


if __name__ == '__main__':
    unittest.main()
