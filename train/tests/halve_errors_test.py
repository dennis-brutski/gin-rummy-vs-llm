import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

from net.halve_errors import halve_errors

SCRIPT = pathlib.Path(__file__).resolve().parent.parent / 'net' / 'halve_errors.py'
LINE = {'i': [1], 'f': [1.0], 'a': [3, 7], 'v': [2.0, -1.0], 'se': [0.0, 2.5]}


class HalveErrorsTest(unittest.TestCase):
    def test_halves_every_error_and_keeps_the_rest(self):
        self.assertEqual(halve_errors(dict(LINE)), {**LINE, 'se': [0.0, 1.25]})

    def test_script_writes_one_line_per_line(self):
        with tempfile.TemporaryDirectory() as d:
            src, out = pathlib.Path(d, 'in.jsonl'), pathlib.Path(d, 'out.jsonl')
            src.write_text(json.dumps(LINE) + '\n' + json.dumps({**LINE, 'se': [4.0, 0.5]}) + '\n')
            subprocess.run([sys.executable, str(SCRIPT), str(src), str(out)], check=True)
            lines = [json.loads(l) for l in out.read_text().splitlines()]
        self.assertEqual([l['se'] for l in lines], [[0.0, 1.25], [2.0, 0.25]])


if __name__ == '__main__':
    unittest.main()
