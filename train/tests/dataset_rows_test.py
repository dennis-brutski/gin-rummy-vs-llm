import unittest

from dataset_rows import join_real_hand, label_line, row


def position(seed, moves=2, legal=('draw stock', 'take discard 5♥')):
    return {
        'seed': seed, 'hand_no': 1, 'history': [{'seat': 0, 'action': 'pass'}] * moves,
        'hands': [['10♥'], ['A♣']], 'legal': list(legal), 'teacher': legal[0],
        'values': {legal[1]: 3.0, legal[0]: -1.5}, 'std_errors': {legal[0]: 0.0, legal[1]: 0.5},
    }


def real(line, values):
    return {**line, 'cheat': line['legal'][1], 'cheat_values': values,
            'cheat_std_errors': {a: 0.25 for a in values}}


class RowTest(unittest.TestCase):
    def test_row_aligns_values_with_legal(self):
        r = row(position(1))
        self.assertEqual(r['values'], [-1.5, 3.0])
        self.assertEqual(r['std_errors'], [0.0, 0.5])
        self.assertEqual(r['hands'], [['10♥'], ['A♣']])

    def test_label_line_undoes_row_and_drops_real_hand_columns(self):
        p = position(3)
        self.assertEqual(label_line(row(p)), p)
        joined = next(join_real_hand([p], [real(p, {'draw stock': 1.0, 'take discard 5♥': 2.0})]))
        self.assertEqual(label_line(joined), p)

    def test_row_rejects_values_for_other_moves(self):
        p = position(7)
        p['values'] = {'draw stock': 1.0, 'pass': 2.0}
        with self.assertRaisesRegex(ValueError, 'seed 7'):
            row(p)


class JoinTest(unittest.TestCase):
    def test_join_stops_when_the_real_row_lists_moves_differently(self):
        a = position(1)
        r = real(a, {'draw stock': 1.0, 'take discard 5♥': 2.0})
        r['legal'] = list(reversed(r['legal']))
        with self.assertRaisesRegex(ValueError, r'\(1, 1, 2\)'):
            list(join_real_hand([a], [r]))

    def test_join_adds_real_hand_columns_in_any_order(self):
        a, b = position(1), position(2)
        rows = list(join_real_hand(
            [a, b],
            [real(b, {'draw stock': 9.0, 'take discard 5♥': 8.0}),
             real(a, {'draw stock': 1.0, 'take discard 5♥': 2.0})]))
        self.assertEqual([r['seed'] for r in rows], [1, 2])
        self.assertEqual(rows[0]['real_hand_values'], [1.0, 2.0])
        self.assertEqual(rows[1]['real_hand_values'], [9.0, 8.0])
        self.assertEqual(rows[0]['real_hand_std_errors'], [0.25, 0.25])
        self.assertEqual(rows[0]['real_hand_best'], 'take discard 5♥')
        self.assertNotIn('cheat_values', rows[0])

    def test_join_stops_on_a_missing_row(self):
        a, b = position(1), position(2)
        with self.assertRaisesRegex(ValueError, r'\(2, 1, 2\)'):
            list(join_real_hand([a, b], [real(a, {'draw stock': 1.0, 'take discard 5♥': 2.0})]))

    def test_join_stops_on_a_duplicate_key(self):
        a = position(1)
        r = real(a, {'draw stock': 1.0, 'take discard 5♥': 2.0})
        with self.assertRaisesRegex(ValueError, r'\(1, 1, 2\)'):
            list(join_real_hand([a], [r, r]))

    def test_join_stops_on_an_extra_row(self):
        a, b = position(1), position(3)
        with self.assertRaisesRegex(ValueError, r'\(3, 1, 2\)'):
            list(join_real_hand([a], [real(a, {'draw stock': 1.0, 'take discard 5♥': 2.0}),
                                      real(b, {'draw stock': 1.0, 'take discard 5♥': 2.0})]))


if __name__ == '__main__':
    unittest.main()
