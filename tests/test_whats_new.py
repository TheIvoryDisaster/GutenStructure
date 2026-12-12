import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
TARGETS = (ROOT / "msbuild" / "Meitou.WhatsNew.targets").read_text(encoding="utf-8")
SOURCE = (ROOT / "msbuild" / "WhatsNew" / "WhatsNew.cs").read_text(encoding="utf-8")
ENGINE_UPDATE = (ROOT / "scripts" / "engine_update.py").read_text(encoding="utf-8")


class WhatsNewTests(unittest.TestCase):
    def test_the_targets_compile_files_that_exist(self):
        for path in re.findall(r'Include="\$\(MSBuildThisFileDirectory\)([^"]+)"', TARGETS):
            self.assertTrue((ROOT / "msbuild" / path).is_file(), path)

    def test_the_embedded_name_is_the_one_the_window_reads(self):
        name = re.search(r'LogicalName="([^"]+)"', TARGETS).group(1)
        self.assertIn(f'Resource = "{name}"', SOURCE)

    def test_the_window_knows_engine_updates_line(self):
        prefix = re.search(r'EngineLine = "([^"]+)"', SOURCE).group(1)
        self.assertIn(f'line = f"{prefix}', ENGINE_UPDATE)

    def test_the_window_types_stay_internal(self):
        self.assertNotRegex(SOURCE, r"^public ", "each mod carries its own copy; public types would clash in tests")
        self.assertNotIn("\npublic ", SOURCE)


if __name__ == "__main__":
    unittest.main()
