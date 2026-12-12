import re
import unittest
from pathlib import Path

WORKFLOW = Path(__file__).resolve().parent.parent / '.github' / 'workflows' / 'package-meitou-mod.yml'
ARTIFACT = re.compile(r'uses: actions/(upload|download)-artifact@[0-9a-f]{40}[^\n]*\n(?:\s+if:[^\n]*\n)?\s+with:\s*\n\s+name: ([^\n]+)')


class PackageArtifactNameTests(unittest.TestCase):
    def test_each_package_uploads_and_downloads_its_own_artifact(self):
        """A repo releasing several packages (KenshiRaces) calls the workflow once per package in one run; a shared artifact name let
        publish download another package's zip ('KenshiAnimations-0.21.0.zip missing')."""
        names = ARTIFACT.findall(WORKFLOW.read_text())
        self.assertEqual(sorted(kind for kind, _ in names), ['download', 'upload'])
        for _, name in names:
            self.assertIn('${{ inputs.slug }}', name)
        self.assertEqual(len({name for _, name in names}), 1)


if __name__ == '__main__':
    unittest.main()
