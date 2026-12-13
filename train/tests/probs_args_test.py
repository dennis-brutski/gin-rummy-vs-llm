import json
import os
import pathlib
import subprocess
import sys
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).resolve().parent.parent / 'probs.py'


class ProbsArgsTest(unittest.TestCase):
    """probs.py checks its arguments and reads its file before it imports torch."""

    def run_script(self, *args):
        return subprocess.run(
            [sys.executable, '-B', str(SCRIPT), *args],
            capture_output=True,
            text=True,
            encoding='utf-8',
        )

    def positions(self, seed):
        line = {
            'seed': seed,
            'phase': 'discard',
            'legal': ['discard 5♣', 'discard 6♣'],
            'letters': ['discard 5♣', 'discard 6♣'],
            'values': {'discard 5♣': 1.0, 'discard 6♣': -1.0},
            'std_errors': {'discard 5♣': 0.0, 'discard 6♣': 0.5},
            'system': 'rules',
            'user': 'hand',
        }
        fd, path = tempfile.mkstemp(suffix='.jsonl')
        with os.fdopen(fd, 'w', encoding='utf-8') as f:
            f.write(json.dumps(line, ensure_ascii=False) + '\n')
        self.addCleanup(os.remove, path)
        return path

    def test_help_names_every_option(self):
        result = self.run_script('--help')
        self.assertEqual(result.returncode, 0, result.stderr)
        for option in ('--base', '--adapter', '--positions', '--use', '--rules', '--count', '--out'):
            self.assertIn(option, result.stdout)

    def test_a_wrong_rules_value_exits_2(self):
        path = self.positions(9_000_000)
        result = self.run_script(
            '--base', 'x', '--positions', path, '--use', 'choose', '--rules', 'maybe', '--out', 'o.jsonl'
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn("--rules: invalid choice: 'maybe'", result.stderr)

    def test_a_seed_outside_the_use_is_refused_with_its_line(self):
        path = self.positions(9_000_000)
        result = self.run_script(
            '--base', 'x', '--positions', path, '--use', 'train', '--rules', 'no', '--out', 'o.jsonl'
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn('line 1', result.stderr)

    def test_a_file_without_positions_is_refused(self):
        fd, path = tempfile.mkstemp(suffix='.jsonl')
        os.close(fd)
        self.addCleanup(os.remove, path)
        result = self.run_script(
            '--base', 'x', '--positions', path, '--use', 'choose', '--rules', 'no', '--out', 'o.jsonl'
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn('no positions', result.stderr)


if __name__ == '__main__':
    unittest.main()
