import json
import os
import tempfile
import unittest

from gin_train.data import (
    Position,
    decision_kind,
    micro_batches,
    move_values,
    read_positions,
    target,
    value_lost,
    value_lost_line,
)


def position(values, *, letters=None, errors=None, phase='discard', legal=None):
    letters = list(values) if letters is None else letters
    return Position(
        seed=1,
        phase=phase,
        legal=list(values) if legal is None else legal,
        letters=letters,
        values=dict(values),
        std_errors=errors if errors is not None else {k: 0.0 for k in values},
        system='',
        user='',
    )


def line(seed, **overrides):
    data = {
        'seed': seed,
        'phase': 'discard',
        'legal': ['discard 5♣', 'discard 6♣'],
        'letters': ['discard 5♣', 'discard 6♣'],
        'values': {'discard 5♣': 1.0, 'discard 6♣': -1.0},
        'std_errors': {'discard 5♣': 0.0, 'discard 6♣': 0.5},
        'system': 'rules',
        'user': 'hand',
    }
    data.update(overrides)
    return {k: v for k, v in data.items() if v is not None}


class DataTest(unittest.TestCase):
    def write(self, lines):
        fd, path = tempfile.mkstemp(suffix='.jsonl')
        with os.fdopen(fd, 'w', encoding='utf-8') as f:
            for item in lines:
                f.write(json.dumps(item, ensure_ascii=False) + '\n')
        self.addCleanup(os.remove, path)
        return path

    def test_clear_best(self):
        t = target(position({'a': 10, 'b': -20}), temperature=2)
        self.assertGreater(t[0], 0.9999)
        self.assertAlmostEqual(sum(t), 1.0)

    def test_near_tie(self):
        t = target(position({'a': 1.0, 'b': 0.5, 'c': -30}), temperature=2)
        self.assertLess(abs(t[0] - t[1]), 0.25)
        self.assertLess(t[2], 0.001)
        self.assertAlmostEqual(sum(t), 1.0)

    def test_temperature(self):
        p = position({'a': 3, 'b': 1, 'c': -2})
        self.assertGreater(min(target(p, temperature=4)), min(target(p, temperature=1)))

    def test_cautious(self):
        p = position({'a': 5, 'b': 6}, errors={'a': 0, 'b': 1})
        raw = target(p, temperature=1)
        cautious = target(p, temperature=1, values='cautious')
        self.assertEqual(raw.index(max(raw)), 1)
        self.assertEqual(cautious.index(max(cautious)), 0)
        self.assertEqual(move_values(p, 'cautious'), [5, 4])
        self.assertEqual(move_values(p, 'raw'), [5, 6])

    def test_best_only(self):
        self.assertEqual(target(position({'a': 1, 'b': 3, 'c': 2}), temperature=2, kind='best'), [0, 1, 0])
        self.assertEqual(target(position({'a': 1, 'b': 3, 'c': 3}), temperature=2, kind='best'), [0, 1, 0])
        self.assertEqual(target(position({'a': 3, 'b': 3}), temperature=2, kind='best'), [1, 0])

    def test_letter_order(self):
        p = position({'a': 10, 'b': -20}, letters=['b', 'a'])
        t = target(p, temperature=2)
        self.assertLess(t[0], 0.0001)
        self.assertGreater(t[1], 0.9999)
        self.assertEqual(move_values(p, 'raw'), [-20, 10])

    def test_value_lost(self):
        p = position({'a': 3, 'b': -1.5})
        self.assertEqual(value_lost(p, 1), 4.5)
        self.assertEqual(value_lost(p, 0), 0)
        self.assertEqual(
            value_lost_line('x', [('draw', 1), ('draw', 2), ('knock or gin', 6)]),
            'x: value lost 3.00 over 3 positions | draw 1.50 (2) | knock or gin 6.00 (1)',
        )
        self.assertEqual(value_lost_line('y', []), 'y: value lost 0.00 over 0 positions')

    def test_kinds(self):
        def kind(phase, legal):
            return decision_kind(position({m: 0 for m in legal}, phase=phase))

        self.assertEqual(kind('upcard', ['pass', 'take upcard 5♣']), 'draw')
        self.assertEqual(kind('discard', ['discard 5♣', 'discard 6♣']), 'discard')
        self.assertEqual(kind('discard', ['discard 5♣', 'knock, discarding 5♣']), 'knock or gin')
        self.assertEqual(kind('discard', ['discard 5♣', 'big gin']), 'knock or gin')
        self.assertEqual(kind('discard', ['discard 5♣', 'gin, discarding 5♣']), 'knock or gin')

    def test_reads_a_position(self):
        [p] = read_positions(self.write([line(9_499_999)]), 'choose')
        self.assertEqual(p.seed, 9_499_999)
        self.assertEqual(p.letters, ['discard 5♣', 'discard 6♣'])
        self.assertEqual(p.values, {'discard 5♣': 1.0, 'discard 6♣': -1.0})
        self.assertEqual(p.std_errors['discard 6♣'], 0.5)
        self.assertEqual((p.phase, p.system, p.user), ('discard', 'rules', 'hand'))

    def test_ranges(self):
        for seed, use in [
            (9_000_000, 'train'),
            (8_999_999, 'choose'),
            (9_500_000, 'choose'),
            (9_499_999, 'final'),
            (10_000_000, 'final'),
        ]:
            with self.subTest(seed=seed, use=use):
                valid = {'train': 1, 'choose': 9_000_001, 'final': 9_500_001}[use]
                path = self.write([line(valid), line(seed)])
                with self.assertRaisesRegex(ValueError, 'line 2'):
                    read_positions(path, use)
        self.assertEqual(len(read_positions(self.write([line(8_999_999)]), 'train')), 1)
        self.assertEqual(len(read_positions(self.write([line(9_000_000)]), 'choose')), 1)
        self.assertEqual(len(read_positions(self.write([line(9_500_000)]), 'final')), 1)
        with self.assertRaises(ValueError):
            read_positions(self.write([line(1)]), 'nope')

    def test_refuses_broken_lines(self):
        for broken in [
            line(1, values=None),
            line(1, letters=None),
            line(1, letters=['discard 5♣']),
            line(1, letters=['discard 5♣', 'discard 6♣', 'discard 7♣']),
            line(1, std_errors=None),
            line(1, std_errors={'discard 5♣': 0.0}),
        ]:
            with self.subTest(broken=broken):
                with self.assertRaisesRegex(ValueError, 'line 3'):
                    read_positions(self.write([line(1), line(2), broken]), 'train')

    def test_micro_batches_are_sorted_by_length(self):
        self.assertEqual(micro_batches([5, 1, 4, 2, 3], 2), [[1, 3], [4, 2], [0]])

    def test_micro_batches_hold_every_index_once(self):
        lengths = [(i * 7) % 10 for i in range(29)]
        batches = micro_batches(lengths, 8)
        self.assertEqual([len(b) for b in batches], [8, 8, 8, 5])
        self.assertEqual(sorted(i for b in batches for i in b), list(range(29)))

    def test_micro_batches_keep_the_order_of_equal_lengths(self):
        self.assertEqual(micro_batches([2, 1, 2, 1, 2], 2), [[1, 3], [0, 2], [4]])


if __name__ == '__main__':
    unittest.main()
