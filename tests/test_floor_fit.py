import json
import tempfile
import unittest
from pathlib import Path

from scripts.floor_fit import candidates, fitted, framework_floor, lowest_floor, rsp_stamp
from scripts.meitou_compat import parse_tags

TAGS = ["v0.27.0", "v0.27.1-nightly.20261210", "v0.28.0", "v0.28.1-nightly.20261214", "v0.28.1-nightly.20261215", "fork-v0.28.0"]


class CandidateTests(unittest.TestCase):
    def setUp(self):
        self.full, self.nightly = parse_tags(TAGS)

    def tags(self, floor, pinned):
        return [r.tag for r in candidates(self.full, self.nightly, floor, pinned)]

    def test_every_release_from_the_floor_to_a_pinned_nightly_then_the_nightly(self):
        self.assertEqual(self.tags((0, 27, 0), "v0.28.1-nightly.20261214"), ["v0.27.0", "v0.28.0", "v0.28.1-nightly.20261214"])

    def test_a_pinned_full_release_is_the_last(self):
        self.assertEqual(self.tags((0, 27, 0), "v0.28.0"), ["v0.27.0", "v0.28.0"])

    def test_a_floor_on_a_nightly_starts_at_the_next_full_release(self):
        self.assertEqual(self.tags((0, 27, 1), "v0.28.0"), ["v0.28.0"])

    def test_an_untagged_engine_tries_every_full_release_from_the_floor(self):
        self.assertEqual(self.tags((0, 27, 0), None), ["v0.27.0", "v0.28.0"])


class FittedTests(unittest.TestCase):
    def setUp(self):
        full, nightly = parse_tags(TAGS)
        self.tried = candidates(full, nightly, (0, 27, 0), "v0.28.1-nightly.20261214")

    def fit(self, passing, floor=(0, 27, 0)):
        return fitted(floor, self.tried, lambda release: release.tag in passing)

    def test_the_floor_stays_when_its_release_has_everything(self):
        self.assertIsNone(self.fit({"v0.27.0", "v0.28.0", "v0.28.1-nightly.20261214"}))

    def test_the_floor_rises_to_the_oldest_release_with_everything(self):
        self.assertEqual(self.fit({"v0.28.0", "v0.28.1-nightly.20261214"}), (0, 28, 0))

    def test_a_member_only_the_pinned_nightly_has_raises_the_floor_to_its_release(self):
        self.assertEqual(self.fit({"v0.28.1-nightly.20261214"}), (0, 28, 1))

    def test_nothing_passing_means_the_pinned_engine(self):
        self.assertEqual(self.fit(set()), (0, 28, 1))

    def test_nothing_to_try_keeps_the_floor(self):
        self.assertIsNone(fitted((0, 27, 0), [], lambda release: False))

    def test_a_floor_on_a_nightly_stays_when_the_next_release_has_everything(self):
        full, nightly = parse_tags(TAGS)
        tried = candidates(full, nightly, (0, 27, 1), "v0.28.0")
        self.assertIsNone(fitted((0, 27, 1), tried, lambda release: True))


class RepositoryTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.root = Path(self.dir.name)

    def manifest(self, folder, game_version):
        (self.root / folder).mkdir()
        (self.root / folder / "meitou.json").write_text(json.dumps({"id": folder.lower(), "gameVersion": game_version}))

    def test_the_rsp_stamp_follows_the_lowest_floor(self):
        self.manifest("Core", ">=0.28.0")
        self.manifest("Pack", ">=0.27.1 <0.29.0")
        self.manifest("Free", "")
        self.assertEqual(lowest_floor(self.root), (0, 27, 1))

    def test_the_rsp_stamp_is_read_beside_other_lines(self):
        (self.root / "Directory.Build.rsp").write_text("-p:AssemblyVersion=0.27.1.0\n-p:ApiCompatValidateAssemblies=false\n")
        self.assertEqual(rsp_stamp(self.root), (0, 27, 1))

    def test_a_mod_needs_its_highest_framework_floor(self):
        frameworks = [("a/A.dll", Path("A.dll"), ">=0.27.0 <0.29.0"), ("b/B.dll", Path("B.dll"), ">=0.28.0"), ("c/C.dll", Path("C.dll"), "")]
        self.assertEqual(framework_floor(frameworks), (0, 28, 0))
        self.assertIsNone(framework_floor([]))


class WorkflowTests(unittest.TestCase):
    """Both engine movers run the floor check and commit what it changes."""

    def test_each_mover_checks_the_floor_and_carries_changes_json(self):
        import yaml
        root = Path(__file__).resolve().parent.parent / ".github" / "workflows"
        for name in ("engine-update.yml", "framework-update.yml"):
            text = (root / name).read_text()
            steps = yaml.safe_load(text)["jobs"]["check"]["steps"]
            runs = "\n".join(step.get("run", "") for step in steps)
            self.assertIn("scripts/floor_fit.py", runs, name)
            self.assertIn("'*/changes.json'", runs, name)
            self.assertIn("*/changes.json) cp", text, name)
            self.assertEqual(yaml.safe_load(text)["jobs"]["check"]["outputs"]["tested"], "${{ steps.collect.outputs.outcome }}", name)


if __name__ == "__main__":
    unittest.main()
