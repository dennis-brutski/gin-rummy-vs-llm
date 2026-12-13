import pathlib
import subprocess
import sys
import unittest

SCRIPT = pathlib.Path(__file__).resolve().parent.parent / 'export.py'


class ExportArgsTest(unittest.TestCase):
    """export.py checks its arguments before it imports torch."""

    def run_script(self, *args):
        return subprocess.run(
            [sys.executable, '-B', str(SCRIPT), *args],
            capture_output=True,
            text=True,
            encoding='utf-8',
        )

    def test_help_names_every_option(self):
        result = self.run_script('--help')
        self.assertEqual(result.returncode, 0, result.stderr)
        for option in ('--base', '--adapter', '--out'):
            self.assertIn(option, result.stdout)

    def test_without_out_exits_2(self):
        result = self.run_script('--base', 'x')
        self.assertEqual(result.returncode, 2)
        self.assertIn('--out', result.stderr)


if __name__ == '__main__':
    unittest.main()
