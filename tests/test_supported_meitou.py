import json
import pathlib
import re
import subprocess
import tempfile
import textwrap
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
WORKFLOW = (ROOT / ".github" / "workflows" / "package-meitou-mod.yml").read_text(encoding="utf-8")
BLOCK = textwrap.dedent(re.search(r"\n( *# supported-meitou:start\n.*?# supported-meitou:end\n)", WORKFLOW, re.S).group(1))


def notes_line(game_version):
    """The supported-versions line the package workflow's Notes step writes for a meitou.json with this gameVersion."""
    with tempfile.TemporaryDirectory() as folder:
        manifest = {"id": "x"} if game_version is None else {"id": "x", "gameVersion": game_version}
        (pathlib.Path(folder) / "Mod").mkdir()
        (pathlib.Path(folder) / "Mod" / "meitou.json").write_text(json.dumps(manifest), encoding="utf-8")
        script = f'MOD_FOLDER=Mod\nset -e\n{BLOCK}echo "$supported"\n'
        return subprocess.run(["bash", "-c", script], cwd=folder, capture_output=True, text=True, check=True).stdout.strip()


class SupportedMeitouTests(unittest.TestCase):
    def test_a_floor_says_newer_and_its_nightlies(self):
        self.assertEqual(notes_line(">=0.27.1"), "Supported Meitou versions: 0.27.1 and newer, 0.27.1 nightly builds included.")

    def test_a_cap_is_named_as_excluded(self):
        self.assertEqual(notes_line(">=0.27.1 <0.28.0"),
                         "Supported Meitou versions: 0.27.1 and newer, up to but not including 0.28.0 (0.27.1 nightly builds included).")

    def test_no_range_means_any(self):
        self.assertEqual(notes_line(None), "Supported Meitou versions: any (the mod sets no `gameVersion`).")
        self.assertEqual(notes_line(" "), "Supported Meitou versions: any (the mod sets no `gameVersion`).")

    def test_an_exact_version(self):
        self.assertEqual(notes_line("0.27.1"), "Supported Meitou version: 0.27.1 only, its nightly builds included.")

    def test_anything_else_is_quoted_as_written(self):
        self.assertEqual(notes_line(">0.27.1 <=0.28.0"), "Supported Meitou versions: `>0.27.1 <=0.28.0`.")
        self.assertEqual(notes_line("^0.27"), "Supported Meitou versions: `^0.27`.")

    def test_the_notes_print_the_line(self):
        notes = WORKFLOW.split("# supported-meitou:end", 1)[1].split("> dist/notes.md", 1)[0]
        self.assertIn('echo "$supported"', notes)


if __name__ == "__main__":
    unittest.main()
