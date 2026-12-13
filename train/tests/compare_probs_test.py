import json
import os
import pathlib
import subprocess
import sys
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).resolve().parent.parent / 'compare_probs.py'


def entry(seed, probabilities, letters=None):
    letters = letters or [f'discard {i}♣' for i in range(2, 2 + len(probabilities))]
    return {'seed': seed, 'letters': letters, 'probabilities': probabilities}


class CompareProbsTest(unittest.TestCase):
    def write(self, lines):
        fd, path = tempfile.mkstemp(suffix='.jsonl')
        with os.fdopen(fd, 'w', encoding='utf-8') as f:
            for item in lines:
                f.write(json.dumps(item, ensure_ascii=False) + '\n')
        self.addCleanup(os.remove, path)
        return path

    def run_script(self, a, b, *extra):
        return subprocess.run(
            [sys.executable, '-B', str(SCRIPT), a, b, *extra],
            capture_output=True,
            text=True,
            encoding='utf-8',
        )

    def test_within_tolerance_exits_0_and_names_the_largest_difference(self):
        a = self.write([entry(9000001, [0.5, 0.3, 0.2]), entry(9000002, [0.9, 0.1])])
        b = self.write([entry(9000002, [0.898, 0.102]), entry(9000001, [0.504, 0.296, 0.2])])
        result = self.run_script(a, b)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('0.004', result.stdout)

    def test_one_probability_off_by_0_02_exits_1_and_names_its_seed(self):
        a = self.write([entry(9000001, [0.5, 0.5]), entry(9000002, [0.7, 0.3])])
        b = self.write([entry(9000001, [0.5, 0.5]), entry(9000002, [0.72, 0.28])])
        result = self.run_script(a, b)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn('9000002', result.stdout)
        self.assertNotIn('9000001', result.stdout)

    def test_a_larger_tolerance_accepts_the_difference(self):
        a = self.write([entry(9000002, [0.7, 0.3])])
        b = self.write([entry(9000002, [0.72, 0.28])])
        result = self.run_script(a, b, '--tolerance', '0.05')
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_other_letters_for_the_same_seed_exit_2(self):
        a = self.write([entry(9000001, [0.5, 0.5], ['discard 5♣', 'discard 6♣'])])
        b = self.write([entry(9000001, [0.5, 0.5], ['discard 6♣', 'discard 5♣'])])
        result = self.run_script(a, b)
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn('9000001', result.stdout + result.stderr)

    def test_a_seed_missing_in_one_file_exits_2(self):
        a = self.write([entry(9000001, [0.5, 0.5]), entry(9000002, [0.7, 0.3])])
        b = self.write([entry(9000001, [0.5, 0.5])])
        result = self.run_script(a, b)
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn('9000002', result.stdout + result.stderr)

    def test_a_nan_probability_exits_2_and_names_its_line(self):
        a = self.write([entry(9000001, [0.5, 0.5]), entry(9000002, [float('nan'), 0.3])])
        b = self.write([entry(9000001, [0.5, 0.5]), entry(9000002, [0.7, 0.3])])
        result = self.run_script(a, b)
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn('line 2', result.stdout + result.stderr)

    def test_an_infinite_probability_exits_2(self):
        a = self.write([entry(9000001, [0.5, 0.5])])
        b = self.write([entry(9000001, [float('inf'), 0.5])])
        result = self.run_script(a, b)
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn('line 1', result.stdout + result.stderr)


if __name__ == '__main__':
    unittest.main()
