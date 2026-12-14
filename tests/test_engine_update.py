import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from scripts.engine_update import floored, main, move_manifests, newest, tag_of

TAGS = {
    "v0.22.1": "a" * 40,
    "v0.22.2-nightly.20261123": "b" * 40,
    "v0.22.2-nightly.20261123.2": "c" * 40,
    "v0.23.0": "d" * 40,
    "v0.23.1-nightly.20261125": "e" * 40,
    "fork-v0.23.0": "f" * 40,
}


class EngineUpdateTests(unittest.TestCase):
    def test_the_newest_build_is_a_nightly_above_the_newest_release(self):
        self.assertEqual(newest(TAGS), "v0.23.1-nightly.20261125")

    def test_a_release_beats_its_own_nightlies(self):
        self.assertEqual(newest({k: v for k, v in TAGS.items() if not k.startswith("v0.23.1")}), "v0.23.0")

    def test_a_second_build_of_the_day_beats_the_first(self):
        self.assertEqual(newest({k: TAGS[k] for k in ("v0.22.2-nightly.20261123", "v0.22.2-nightly.20261123.2")}), "v0.22.2-nightly.20261123.2")

    def test_a_fork_commit_has_no_tag(self):
        self.assertIsNone(tag_of(TAGS, "9" * 40))
        self.assertIsNone(tag_of(TAGS, "f" * 40))
        self.assertEqual(tag_of(TAGS, "d" * 40), "v0.23.0")

    def test_the_floor_moves_and_a_cap_it_reaches_goes(self):
        self.assertEqual(floored(">=0.22.2 <0.23.0", (0, 23, 1)), ">=0.23.1")
        self.assertEqual(floored(">=0.22.2 <0.24.0", (0, 23, 1)), ">=0.23.1 <0.24.0")
        self.assertEqual(floored(">=0.20.1", (0, 23, 1)), ">=0.23.1")
        self.assertEqual(floored("<0.24.0", (0, 23, 1)), ">=0.23.1 <0.24.0")


class RepositoryTests(unittest.TestCase):
    def setUp(self):
        # Outside a repository the script reads no releases; in Actions GITHUB_REPOSITORY would send the tests to the GitHub API.
        env = mock.patch.dict(os.environ)
        env.start()
        self.addCleanup(env.stop)
        os.environ.pop("GITHUB_REPOSITORY", None)
        self.dir = tempfile.TemporaryDirectory()
        self.root = Path(self.dir.name)
        (self.root / "tags.json").write_text(json.dumps(TAGS))
        (self.root / "Directory.Build.rsp").write_text("-p:AssemblyVersion=0.22.2.0\n")
        (self.root / "Mod").mkdir()
        self.manifest = self.root / "Mod" / "meitou.json"
        self.manifest.write_text(json.dumps({"id": "m", "version": "0.1.0", "gameVersion": ">=0.22.2 <0.23.0"}))
        self.summary = self.root / "summary.md"

    def tearDown(self):
        self.dir.cleanup()

    def run_update(self, *extra, lock=None):
        (self.root / "meitou.lock.json").write_text(json.dumps({"format": 1, "frameworks": lock or []}))
        args = ["--root", str(self.root), "--tags", str(self.root / "tags.json"), "--summary", str(self.summary), *extra]
        from io import StringIO
        from contextlib import redirect_stdout
        out = StringIO()
        with redirect_stdout(out):
            main(args)
        return out.getvalue().strip()

    def test_an_old_pin_moves_to_the_newest_build_and_keeps_its_floor(self):
        self.assertEqual(self.run_update("--current", "b" * 40), "e" * 40)
        self.assertEqual((self.root / "Directory.Build.rsp").read_text(),
                         "-p:AssemblyVersion=0.22.2.0\n-p:ApiCompatValidateAssemblies=false\n")
        self.assertEqual(json.loads(self.manifest.read_text()), {"id": "m", "version": "0.1.0", "gameVersion": ">=0.22.2 <0.23.0"})
        self.assertIn("v0.23.1-nightly.20261125", self.summary.read_text())

    def test_the_api_check_line_is_added_once(self):
        (self.root / "Directory.Build.rsp").write_text("-p:AssemblyVersion=0.22.2.0\n-p:ApiCompatValidateAssemblies=false\n")
        self.run_update("--current", "b" * 40)
        self.assertEqual((self.root / "Directory.Build.rsp").read_text().count("ApiCompat"), 1)

    def test_a_fork_commit_moves_too(self):
        self.assertEqual(self.run_update("--current", "9" * 40), "e" * 40)

    def test_the_newest_build_stays(self):
        self.assertEqual(self.run_update("--current", "e" * 40), "")
        self.assertEqual(json.loads(self.manifest.read_text())["gameVersion"], ">=0.22.2 <0.23.0")

    def test_a_repository_locking_frameworks_follows_them(self):
        self.assertEqual(self.run_update("--current", "b" * 40, lock=[{"id": "x"}]), "")

    def test_framework_update_keeps_the_floor_and_turns_the_api_check_off(self):
        self.assertEqual(self.run_update("--engine", "d" * 40, lock=[{"id": "x"}]), "")
        self.assertEqual((self.root / "Directory.Build.rsp").read_text(),
                         "-p:AssemblyVersion=0.22.2.0\n-p:ApiCompatValidateAssemblies=false\n")
        self.assertEqual(json.loads(self.manifest.read_text())["gameVersion"], ">=0.22.2 <0.23.0")


class RaisedFloorTests(unittest.TestCase):
    """move_manifests, as scripts/floor_fit.py calls it for a floor RefCheck found too low."""

    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.root = Path(self.dir.name)
        (self.root / "Mod").mkdir()
        self.manifest = self.root / "Mod" / "meitou.json"
        self.manifest.write_text(json.dumps({"id": "m", "version": "0.1.0", "gameVersion": ">=0.22.2 <0.23.0"}))
        (self.root / "Pack").mkdir()
        self.pack = self.root / "Pack" / "meitou.json"
        self.pack.write_text(json.dumps({"id": "p", "version": "0.2.0", "gameVersion": ">=0.22.2"}))
        self.released = [{"assets": [{"name": "Mod-0.1.0.zip"}, {"name": "Pack-0.2.0.zip"}]}]

    def test_only_the_named_folders_move(self):
        notes = []
        move_manifests(self.root, {"Mod": (0, 23, 1)}, self.released, notes)
        self.assertEqual(json.loads(self.manifest.read_text())["gameVersion"], ">=0.23.1")
        self.assertEqual(json.loads(self.manifest.read_text())["version"], "0.1.1")
        self.assertEqual(json.loads(self.pack.read_text()), {"id": "p", "version": "0.2.0", "gameVersion": ">=0.22.2"})

    def test_a_bumped_version_gets_a_line_in_changes_json(self):
        changes = self.root / "Mod" / "changes.json"
        changes.write_text(json.dumps([{"version": "0.1.0", "lines": ["First."]}]))
        notes = []
        move_manifests(self.root, {"Mod": (0, 23, 1)}, self.released, notes)
        entries = json.loads(changes.read_text())
        self.assertEqual([entry["version"] for entry in entries], ["0.1.1", "0.1.0"])
        self.assertEqual(entries[0]["lines"], ["Works with Meitou 0.23.1 and newer (it needs that version now)."])
        self.assertTrue(any("changes.json" in note for note in notes))

    def test_an_unreleased_version_leaves_changes_json(self):
        changes = self.root / "Mod" / "changes.json"
        changes.write_text(json.dumps([{"version": "0.1.0", "lines": ["First."]}]))
        move_manifests(self.root, {"Mod": (0, 23, 1)}, [], [])
        self.assertEqual(len(json.loads(changes.read_text())), 1)
        self.assertEqual(json.loads(self.manifest.read_text())["version"], "0.1.0")

    def test_bump_only_raises_the_floor_but_keeps_other_versions(self):
        notes = []
        move_manifests(self.root, {"Mod": (0, 23, 1), "Pack": (0, 23, 1)}, self.released, notes, {"Mod"})
        core = json.loads(self.manifest.read_text())
        other = json.loads(self.pack.read_text())
        self.assertEqual((core["version"], core["gameVersion"]), ("0.1.1", ">=0.23.1"))
        self.assertEqual((other["version"], other["gameVersion"]), ("0.2.0", ">=0.23.1"))
        self.assertTrue(any("Versions kept" in note for note in notes))


if __name__ == "__main__":
    unittest.main()
