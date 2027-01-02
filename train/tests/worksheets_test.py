import random
import unittest

from gin_train.worksheet import move_target, render
from tests.worksheet_test import every_word, judged
from worksheets import Words, against_truth, example, steps_of, worse_facts


def letters(text, add_special_tokens=False):
    """A tokenizer with one token per letter."""
    return {'input_ids': [ord(c) for c in text]}


letters.decode = lambda ids: ''.join(map(chr, ids))


class WordsTest(unittest.TestCase):
    def test_every_text_is_read_back(self):
        for mode in ('own', 'letters'):
            words = Words(mode, letters)
            for fmt in ('move', 'values', 'worksheet'):
                wrote = [w for p in render(every_word(), fmt, random.Random(1)) for w in p.words]
                self.assertEqual(words.decode(words.encode(wrote)), wrote)

    def test_right_answers_are_allowed_and_illegal_moves_are_not(self):
        for mode in ('own', 'letters'):
            words = Words(mode, letters)
            for fmt in ('move', 'values', 'worksheet'):
                moves = {tuple(words.encode(m)) for m in judged()['steps'][-1]['sheet']['judge']['moves']}
                for piece in render(judged(), fmt, random.Random(1)):
                    if piece.kind not in ('fact', 'clue', 'forecast', 'value', 'move'):
                        continue
                    line = ()
                    for row in words.encode(piece.words):
                        options = words.allowed(line, moves, fmt)
                        self.assertTrue(options is None or row in options, (mode, fmt, piece.words))
                        line += (row,)
                self.assertNotIn(words.end, words.allowed((), moves, fmt))
                card = tuple(words.encode(['Ac']))
                self.assertNotIn(card[-1], words.allowed(card[:-1], moves, fmt))


class ExampleTest(unittest.TestCase):
    def test_a_move_learns_all_values_and_the_rest_one_word(self):
        for mode in ('own', 'letters'):
            words = Words(mode, letters)
            rows, learn = example(judged(), 'move', random.Random(1), 2, words)
            by_place = {}
            for place, _, p in learn:
                by_place[place] = by_place.get(place, 0) + p
            for total in by_place.values():
                self.assertAlmostEqual(total, 1)
            if mode == 'own':
                of_move = sorted(p for place, _, p in learn if place == len(rows) - 2)
                wanted = sorted(move_target(judged()['steps'][-1]['sheet'], 2).values())
                for got, want in zip(of_move, wanted, strict=True):
                    self.assertAlmostEqual(got, want)

    def test_given_words_are_not_learned(self):
        words = Words('own', letters)
        pieces = render(judged(), 'worksheet', random.Random(1))
        _, learn = example(judged(), 'worksheet', random.Random(1), 2, words)
        self.assertEqual(len({place for place, _, _ in learn}), sum(len(p.words) for p in pieces if p.kind != 'given'))


    def test_hidden_cards_are_not_in_the_text(self):
        words = Words('own', letters)
        rows, learn = example(judged(), 'worksheet', random.Random(1), 2, words, hide=1)
        self.assertNotIn('you', words.decode(rows))
        # Three forecasts of 5 words, three values of 3, the move and its end.
        self.assertEqual(len({place for place, _, _ in learn}), 15 + 9 + 2)


    def test_a_value_learns_its_neighbours_with_the_right_average(self):
        words = Words('own', letters)
        for value in (0, -1, -4, -30, -199, -200):
            near = [(words.values[row], p) for row, p in words.near(value)]
            self.assertAlmostEqual(sum(p for _, p in near), 1)
            self.assertAlmostEqual(sum(n * p for n, p in near), value)
        _, learn = example(judged(), 'values', random.Random(1), 2, words)
        totals = {}
        for place, _, p in learn:
            totals[place] = totals.get(place, 0) + p
        for total in totals.values():
            self.assertAlmostEqual(total, 1)


class StepsTest(unittest.TestCase):
    def test_each_pass_has_every_hand_once(self):
        lengths = [random.Random(i).randrange(50, 3000) for i in range(200)]
        seen = sorted(x for step in steps_of(lengths, 2, 1) for x in step)
        self.assertEqual(seen, [(n, i) for n in range(2) for i in range(200)])


class WorseFactsTest(unittest.TestCase):
    def counts(self, values):
        """With a model that writes `values` whatever the facts are."""
        from gin_train.worksheet import read_answer

        words, sheet = Words('own', letters), judged()['steps'][-1]['sheet']
        facts = 'meld 9h Th Jh Qh \n holds As \n Ks none 24 \n 8s threw 9s 12 \n ready 7 \n Ks 45 5 2 9 1 40 \n 8s 47 6 4 9 1 41 \n'.split(' ')
        first = 'Ks 0 \n 8s -3 \n Ks \n'.split(' ')

        class Model:
            def write(self, asked, fmt, limit, tell=None):
                return [words.encode(values.split(' ')) for _ in asked]

        model = Model()
        model.words = words
        answer = read_answer(facts + first, sheet, 'worksheet')
        return worse_facts(model, [((None, None, sheet, ['you', 'Ks', '\n'], set()), facts + first, answer)], 9)

    def test_counts_only_the_changed_moves_value(self):
        # The gap shrinks: that is a fall for the favourite Ks, not for 8s.
        got = self.counts('Ks 0 \n 8s -1 \n Ks \n')
        self.assertEqual(got['favourite'], {'tried': 7, 'fell': 7})
        self.assertEqual(got['second'], {'tried': 7, 'fell': 0})
        self.assertEqual(got['all'], {'tried': 14, 'fell': 7})

    def test_the_same_values_are_no_fall(self):
        self.assertEqual(self.counts('Ks 0 \n 8s -3 \n Ks \n')['all'], {'tried': 14, 'fell': 0})


class AgainstTruthTest(unittest.TestCase):
    def test_chances_are_sorted_by_tens_and_compared_with_the_real_cards(self):
        from gin_train.worksheet import read_answer

        sheet = judged()['steps'][-1]['sheet']  # it can use Kd and is not ready
        answer = read_answer('Kd none 30 \n Ks none 35 \n 9s none 31 \n ready 100 \n Ks \n'.split(' '), sheet, 'worksheet')
        self.assertEqual(against_truth([(answer, sheet)]), [
            {'what': 'card', 'from': 30, 'count': 2, 'written': 32.5, 'true': 50},
            {'what': 'ready', 'from': 90, 'count': 1, 'written': 100, 'true': 0},
        ])


if __name__ == '__main__':
    unittest.main()
