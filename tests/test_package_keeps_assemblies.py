import json
import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

WORKFLOW = Path(__file__).resolve().parent.parent / '.github' / 'workflows' / 'package-meitou-mod.yml'


def keep_script():
    """The pack step's lines that choose which published files stay: from the clean-up to the check that each kept DLL is there."""
    text = WORKFLOW.read_text()
    match = re.search(r'\n( +)find "\$out" -mindepth 1.*?\n\1done\n(?:.*?\n)*?\1for dll in "\$\{listed\[@\]\}" \$PRIVATE_ASSEMBLIES; do\n.*?\n\1done\n',
                      text, re.S)
    assert match, 'pack step clean-up not found'
    indent = match.group(1)
    return '\n'.join(line[len(indent):] for line in match.group(0).strip('\n').split('\n'))


class PackageKeepsAssembliesTests(unittest.TestCase):
    def run_keep(self, files, assemblies, private=''):
        with tempfile.TemporaryDirectory() as root:
            mod = Path(root, 'LogisticsCore')
            mod.mkdir()
            (mod / 'meitou.json').write_text(json.dumps({'assemblies': assemblies}))
            out = Path(root, 'out')
            out.mkdir()
            for name in files:
                (out / name).write_text('x')
            (out / 'runtimes').mkdir()
            env = dict(os.environ, out=str(out), MOD_FOLDER='LogisticsCore', PRIVATE_ASSEMBLIES=private)
            result = subprocess.run(['bash', '-euo', 'pipefail', '-c', keep_script()], cwd=root, env=env, capture_output=True, text=True)
            return result, sorted(p.name for p in out.iterdir())

    def test_manifest_assemblies_and_private_ones_stay_with_their_pdbs(self):
        """A framework exports a contract DLL its meitou.json lists, and ships a private library beside it; packing kept only <Mod>.dll, so a
        dependent locking it had no contract to reference and the game no library to load."""
        files = ['LogisticsCore.dll', 'LogisticsCore.pdb', 'LogisticsCore.Contracts.dll', 'LogisticsCore.Contracts.pdb', 'LogisticsSeed.dll',
                 'LogisticsSeed.pdb', 'Meitou.Core.dll', 'MoonSharp.dll', 'meitou.json', 'LogisticsCore.deps.json']
        result, kept = self.run_keep(files, ['LogisticsCore.Contracts.dll', 'LogisticsCore.dll'], 'LogisticsSeed.dll')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(kept, ['LogisticsCore.Contracts.dll', 'LogisticsCore.Contracts.pdb', 'LogisticsCore.dll', 'LogisticsCore.pdb',
                                'LogisticsSeed.dll', 'LogisticsSeed.pdb', 'meitou.json'])

    def test_a_listed_assembly_missing_from_the_build_fails(self):
        result, _ = self.run_keep(['LogisticsCore.dll', 'meitou.json'], ['LogisticsCore.Contracts.dll', 'LogisticsCore.dll'])
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('LogisticsCore.Contracts.dll missing', result.stderr)

    def test_a_single_dll_mod_keeps_what_it_kept_before(self):
        result, kept = self.run_keep(['LogisticsCore.dll', 'LogisticsCore.pdb', 'Other.dll', 'meitou.json'], ['LogisticsCore.dll'])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(kept, ['LogisticsCore.dll', 'LogisticsCore.pdb', 'meitou.json'])


if __name__ == '__main__':
    unittest.main()
