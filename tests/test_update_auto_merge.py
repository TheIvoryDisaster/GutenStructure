"""The update workflows hand the merge to GitHub's auto-merge instead of holding a runner while the PR's CI waits in the queue."""
import unittest
from pathlib import Path

import yaml

WORKFLOWS = Path(__file__).resolve().parents[1] / ".github" / "workflows"


def propose_steps(name):
    workflow = yaml.safe_load((WORKFLOWS / name).read_text())
    return {step.get("name"): step for step in workflow["jobs"]["propose"]["steps"]}


class UpdateAutoMergeTests(unittest.TestCase):
    def test_bot_prs_queue_an_auto_merge(self):
        for name in ("engine-update.yml", "framework-update.yml"):
            with self.subTest(name):
                queue = propose_steps(name)["Queue the merge"]
                self.assertIn('[ "$HAS_APP" = true ] && gh pr merge "$NUMBER" --auto --merge', queue["run"])
                self.assertIn("--disable-auto", queue["run"])

    def test_waiting_for_ci_is_only_the_fallback(self):
        for name in ("engine-update.yml", "framework-update.yml"):
            with self.subTest(name):
                steps = propose_steps(name)
                for step in ("Run the caller's CI on the update", "Merge or report"):
                    self.assertEqual(steps[step]["if"], "steps.auto.outputs.queued == 'false'")
                self.assertIn("gh run watch", steps["Run the caller's CI on the update"]["run"])


if __name__ == "__main__":
    unittest.main()
