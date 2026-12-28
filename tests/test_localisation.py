import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
TARGETS = (ROOT / "msbuild" / "Meitou.Localisation.targets").read_text(encoding="utf-8")
SOURCE = (ROOT / "msbuild" / "Localisation" / "ModText.cs").read_text(encoding="utf-8")
TESTS = (ROOT / "msbuild" / "Localisation" / "ModTextTests.cs").read_text(encoding="utf-8")
WHATS_NEW = (ROOT / "msbuild" / "WhatsNew" / "WhatsNew.cs").read_text(encoding="utf-8")
KENSHI = ["de_DE", "es_ES", "fr_FR", "it_IT", "ja_JP", "ko_KR", "pt_BR", "ru_RU", "uk_UA", "zh_CN"]


def languages(text):
    return re.findall(r'"([a-z]{2}_[A-Z]{2})"', re.search(r"Languages = \[([^\]]+)\]", text).group(1))


class LocalisationTests(unittest.TestCase):
    def test_the_targets_compile_files_that_exist(self):
        for path in re.findall(r'Include="\$\(MSBuildThisFileDirectory\)([^"]+)"', TARGETS):
            self.assertTrue((ROOT / "msbuild" / path).is_file(), path)

    def test_the_embedded_names_are_the_ones_the_reader_and_tests_read(self):
        name = re.search(r'LogicalName="([^"%]+)%\(Filename\)\.json"', TARGETS).group(1)
        self.assertIn(f'ResourcePrefix = "{name}"', SOURCE)
        self.assertIn(f'Prefix = "{name}"', TESTS)

    def test_reader_and_tests_list_every_kenshi_language(self):
        self.assertEqual(KENSHI, languages(SOURCE))
        self.assertEqual(KENSHI, languages(TESTS))

    def test_the_whats_new_title_has_every_kenshi_language(self):
        for code in ["en_GB", *KENSHI]:
            self.assertIn(f'["{code}"] = "', WHATS_NEW)

    def test_the_reader_stays_internal(self):
        self.assertNotIn("\npublic ", SOURCE, "each mod carries its own copy; public types would clash")


if __name__ == "__main__":
    unittest.main()
