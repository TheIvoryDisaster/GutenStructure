import re
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parent.parent
WORKFLOWS = ROOT / '.github' / 'workflows'


def run_lines(job):
    """Every line of every run step of a job."""
    return [line.strip() for step in job['steps'] for line in step.get('run', '').splitlines()]


class UpstreamSourceTests(unittest.TestCase):
    def setUp(self):
        workflow = yaml.safe_load((WORKFLOWS / 'upstream-compatibility.yml').read_text())
        self.lines = run_lines(workflow['jobs']['upstream-source'])

    def test_build_turns_off_masters_api_check(self):
        """Master's API check fails (CP0003) on an engine stamped with the pin's release once upstream has released past it."""
        builds = [line for line in self.lines if line.startswith('dotnet build ')]
        self.assertEqual(len(builds), 1)
        self.assertIn('-p:ApiCompatValidateAssemblies=false', builds[0].split())

    def test_build_keeps_the_callers_release_stamp(self):
        """Callers' tests check that the engine references match their gameVersion floor, which the Directory.Build.rsp stamp sets."""
        dotnet = [line for line in self.lines if line.startswith('dotnet ')]
        self.assertTrue(dotnet)
        for line in dotnet:
            self.assertNotIn('-noAutoResponse', line.split(), line)
            self.assertNotIn('-noautorsp', line.lower().split(), line)


class EngineUpdateCallerTests(unittest.TestCase):
    def test_documented_caller_moves_the_engine_only_at_night(self):
        """Engine moves run nightly with a backup hour for a dropped run, never on a merge into beta, where their CI held up the day's work."""
        doc = (ROOT / 'docs' / 'engine-update.md').read_text()
        block = re.search(r'```yaml\n(.*?)```', doc, re.S).group(1)
        caller = yaml.safe_load(block)
        triggers = caller[True] if True in caller else caller['on']  # PyYAML reads a bare `on` key as True
        self.assertIn('workflow_dispatch', triggers)
        self.assertNotIn('push', triggers)
        minute, hours, *rest = triggers['schedule'][0]['cron'].split()
        self.assertEqual(rest, ['*', '*', '*'])
        self.assertEqual(len(hours.split(',')), 2, 'a second hour covers a night GitHub drops the first run')
        self.assertTrue(all(6 <= int(hour) <= 10 for hour in hours.split(',')), 'the runs fall in the New York night')

if __name__ == '__main__':
    unittest.main()
