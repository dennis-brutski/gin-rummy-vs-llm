import contextlib
import io
import json
import math
import os
import tempfile
import unittest

from compare_worksheets import main
from gin_train.compare_runs import compare, read_judged


def line(run, run_seed, seed, step, lost, kind='discard'):
    return {
        'run': run, 'run_seed': run_seed, 'seed': seed, 'hand': 0, 'seat': 0, 'step': step, 'kind': kind, 'lost': lost,
    }


# Game 1 has three decisions, game 2 has one; `move` always loses 2.
DECISIONS = ((1, 0, 'draw'), (1, 1, 'discard'), (1, 2, 'discard'), (2, 0, 'discard'))
MOVE = [line('move', s, game, step, 2, kind) for s in (1, 2) for game, step, kind in DECISIONS]
# Differences by run seed: 1: -1, 0, 0, 1 and 2: -1, -2, -2, 1. Averaged: -1, -1, -1, 1.
LOST = {1: (1, 2, 2, 3), 2: (1, 0, 0, 3)}
SHEET = [
    line('worksheet', s, game, step, lost, kind)
    for s in (1, 2) for (game, step, kind), lost in zip(DECISIONS, LOST[s])
]


class CompareRunsTest(unittest.TestCase):
    def test_compare_averages_seeds_and_groups_games(self):
        result = compare(MOVE, list(reversed(SHEET)))
        # Over the decisions: (-1 - 1 - 1 + 1) / 4.
        self.assertAlmostEqual(result.mean, -0.5)
        # The games' means are -1 and 1: standard deviation sqrt(2), over sqrt(2) for two games.
        self.assertAlmostEqual(result.error, 1)
        self.assertEqual(list(result.by_run_seed), [1, 2])
        self.assertAlmostEqual(result.by_run_seed[1].mean, 0)
        self.assertAlmostEqual(result.by_run_seed[2].mean, -1)
        # Games' means -1/3 and 1, and -5/3 and 1: half of their distance.
        self.assertAlmostEqual(result.by_run_seed[1].error, 2 / 3)
        self.assertAlmostEqual(result.by_run_seed[2].error, 4 / 3)
        self.assertEqual(list(result.by_kind), ['draw', 'discard'])
        self.assertAlmostEqual(result.by_kind['discard'].mean, -1 / 3)
        self.assertAlmostEqual(result.by_kind['discard'].error, 1)
        self.assertEqual(result.by_kind['draw'].mean, -1)
        # One game says nothing about the spread between games.
        self.assertTrue(math.isnan(result.by_kind['draw'].error))

    def test_compare_refuses_other_decisions(self):
        other_kind = [{**SHEET[0], 'kind': 'knock'}, *SHEET[1:]]
        one_seed = [x for x in SHEET if x['run_seed'] == 1]
        for b in (SHEET[1:], SHEET + [line('worksheet', 1, 3, 0, 1)], SHEET + SHEET[:1], other_kind, one_seed, []):
            with self.assertRaises(ValueError):
                compare(MOVE, b)
            with self.assertRaises(ValueError):
                compare(b, MOVE)
        with self.assertRaises(ValueError):
            compare([], [])

    def write(self, folder, name, lines):
        os.mkdir(os.path.join(folder, name))
        path = os.path.join(folder, name, 'judged.jsonl')
        with open(path, 'w', encoding='utf-8') as f:
            f.writelines(json.dumps(x) + '\n' for x in lines)
        return path

    def run_main(self, *args):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = main(list(args))
        return code, out.getvalue()

    def test_the_script_prints_means_and_differences(self):
        with tempfile.TemporaryDirectory() as folder:
            a = self.write(folder, 'a', MOVE)
            # A run may be spread over folders, one for each run seed.
            self.write(folder, 'b1', SHEET[:4])
            self.write(folder, 'b2', SHEET[4:])
            code, out = self.run_main(a, os.path.join(folder, 'b1'), os.path.join(folder, 'b2'))
        self.assertEqual(code, 0)
        self.assertIn('move: loses 2.00 over 4 decisions', out)
        self.assertIn('worksheet: loses 1.50 over 4 decisions', out)
        self.assertIn('worksheet loses 0.50 ± 1.00 less than move\n', out)
        self.assertIn('  run seed 2: 1.00 ± 1.33 less\n', out)
        self.assertIn('  discard: 0.33 ± 1.00 less\n', out)

    def test_the_script_refuses_runs_it_cannot_compare(self):
        with tempfile.TemporaryDirectory() as folder:
            a = self.write(folder, 'a', MOVE)
            b = self.write(folder, 'b', SHEET[1:])
            self.assertEqual(self.run_main(a, b)[0], 2)
            self.assertEqual(self.run_main(a, os.path.join(folder, 'none'))[0], 2)
            self.assertEqual(self.run_main(a)[0], 2)

    def test_a_broken_line_is_named(self):
        whole = json.dumps(MOVE[0])
        for broken in (
            whole[:40],
            '[]',
            json.dumps({**MOVE[0], 'kind': 'gin'}),
            json.dumps({**MOVE[0], 'lost': None}),
            json.dumps({**MOVE[0], 'lost': math.nan}),
            json.dumps({k: v for k, v in MOVE[0].items() if k != 'step'}),
        ):
            with tempfile.TemporaryDirectory() as folder:
                path = os.path.join(folder, 'judged.jsonl')
                with open(path, 'w', encoding='utf-8') as f:
                    f.write(whole + '\n' + broken)
                with self.assertRaisesRegex(ValueError, 'line 2'):
                    read_judged(path)


if __name__ == '__main__':
    unittest.main()
