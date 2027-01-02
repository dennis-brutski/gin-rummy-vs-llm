import copy
import itertools
import json
import os
import random
import tempfile
import unittest

from gin_train.worksheet import (
    FORMATS,
    VOCAB,
    move_target,
    points,
    prompts,
    read_answer,
    read_hands,
    render,
    text,
    worsen,
)

EXAMPLE = {
    'seed': 7000000, 'hand': 3, 'seat': 0, 'scores': [24, 41], 'steps': [
        {'saw': ['up', 'As']}, {'saw': ['opp', 'take']}, {'saw': ['opp', '9s']},
        {'do': ['stock']}, {'saw': ['+', 'Kd']},
        {'do': ['Ks'], 'sheet': {
            'hand': ['3c', '5d', '9c', 'Td', 'Kd', '9h', 'Th', 'Jh', 'Qh', '8s', 'Ks'],
            'melds': [['9h', 'Th', 'Jh', 'Qh']], 'holds': ['As'],
            'moves': [['Ks'], ['Kd'], ['8s']],
            'facts': [[45, 5, 2, 0, 0, 40], [45, 5, 2, 0, 0, 40], [47, 6, 4, 0, 0, 41]],
            'forecasts': [[58, 15, 11], [57, 15, 11], [55, 15, 12]],
            'chances': [0.61, 0.60, 0.58],
            'opponent': [['Ks', 'none', '24'], ['Kd', 'none', '30'], ['8s', 'threw', '9s', '12']], 'ready': 7,
            'really': {'hand': [], 'uses': ['Kd'], 'ready': False},
        }},
    ],
}

GIVEN = """\
hand 3 score 24 41
up As
opp take
opp 9s
stock
+ Kd
you 3c 5d 8s 9c 9h Td Th Jh Qh Kd Ks
"""
MELDS = """\
meld 9h Th Jh Qh
holds As
"""
CLUES = """\
Ks none 24
8s threw 9s 12
Kd none 30
ready 7
"""
FACTS = MELDS + CLUES + """\
Ks 45 5 2 0 0 40
8s 47 6 4 0 0 41
Kd 45 5 2 0 0 40
"""
EIGHT = '8s 47 6 4 0 0 41'
FORECASTS = """\
Ks 58 15 11
8s 55 15 12
Kd 57 15 11
"""
VALUES = """\
Ks 0
8s -30
Kd -10
"""


def words_of(pieces):
    return [word for piece in pieces for word in piece.words]


def split(written):
    """The words of whole lines as `text` writes them."""
    return [word for line in written.splitlines() for word in [*line.split(), '\n']]


def example_order():
    """The seed of an rng that puts the candidates in the order of the texts above."""
    for seed in range(1000):
        if text(words_of(render(EXAMPLE, 'worksheet', random.Random(seed)))).endswith(FACTS + FORECASTS + VALUES + 'Ks\n'):
            return seed
    raise AssertionError('no rng writes the candidates as Ks, 8s, Kd')


def judged():
    """The example with a `judge`, in which 3c is the worst of four legal moves."""
    hand = copy.deepcopy(EXAMPLE)
    hand['steps'][-1]['sheet']['judge'] = {
        'moves': [['3c'], ['Kd'], ['8s'], ['Ks']],
        'facts': [[52, 4, 1, 0, 0, 47], [45, 5, 2, 0, 0, 40], [47, 6, 4, 0, 0, 41], [45, 5, 2, 0, 0, 40]],
        'forecasts': [[38, 13, 15], [57, 15, 11], [55, 15, 12], [58, 15, 11]],
        'chances': [0.40, 0.60, 0.58, 0.61],
        'opponent': [['3c', 'none', '9'], ['Kd', 'none', '30'], ['8s', 'threw', '9s', '12'], ['Ks', 'none', '24']],
    }
    return hand


def every_word():
    """A hand with every kind of step and move, sheets without melds and held cards, and a judge in two sheets."""
    hand = judged()
    cards = ['2c', '3c', 'Ac', '7d']
    hand['steps'] += [
        {'saw': ['opp', 'pass']}, {'saw': ['opp', 'stock']},
        {'do': ['take'], 'sheet': {
            'hand': cards, 'melds': [], 'holds': [],
            'moves': [['take'], ['stock'], ['pass']],
            'facts': [[10, 3, 0, 9, 1, 8], [13, 3, 0, 9, 1, 8], [13, 3, 0, 9, 1, 8]],
            'forecasts': [[90, 20, 9], [50, 12, 9], [10, 5, 30]],
            'chances': [0.9, 0.5, 0.1], 'opponent': [], 'ready': 100,
        }},
        {'do': ['knock', '7d'], 'sheet': {
            'hand': cards, 'melds': [['3c', 'Ac', '2c']], 'holds': ['Ks', 'Kc'],
            'moves': [['knock', '7d'], ['7d']],
            'facts': [[0, 3, 0, 9, 1, 8], [0, 3, 0, 9, 1, 8]],
            'forecasts': [[90, 20, 9], [90, 20, 9]],
            'chances': [0.9, 0.9], 'opponent': [['7d', 'refused', '7h', 'took', '6d', '0']], 'ready': 0,
            'really': {'hand': [], 'uses': ['7d', '2c'], 'ready': True},
            'judge': {
                'moves': [['knock', '7d'], ['7d'], ['2c']],
                'facts': [[0, 3, 0, 9, 1, 8], [0, 3, 0, 9, 1, 8], [11, 1, 6, 2, 0, 12]],
                'forecasts': [[90, 20, 9], [90, 20, 9], [20, 5, 30]],
                'chances': [0.9, 0.9, 0.2],
                'opponent': [['7d', 'refused', '7h', 'took', '6d', '0'], ['2c', 'none', '55']],
            },
        }},
        {'do': ['pass']}, {'do': ['gin', '7d']}, {'do': ['gin']},
    ]
    return hand


class WorksheetTest(unittest.TestCase):
    def read(self, content, use='train'):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, 'hands.jsonl')
            with open(path, 'w', encoding='utf-8') as f:
                f.write(content)
            return read_hands(path, use)

    def test_the_example_is_written_exactly(self):
        pieces = render(EXAMPLE, 'worksheet', random.Random(example_order()))
        self.assertEqual(text(words_of(pieces)), GIVEN + FACTS + FORECASTS + VALUES + 'Ks\n')
        self.assertEqual(
            [piece.kind for piece in pieces],
            ['given'] * 4 + ['word'] + ['given'] * 2 + ['fact'] * 2 + ['clue'] * 4 + ['fact'] * 3 + ['forecast'] * 3 + ['value'] * 3 + ['move'],
        )

    def test_values_and_move_leave_out_facts(self):
        seed = example_order()
        self.assertEqual(text(words_of(render(EXAMPLE, 'values', random.Random(seed)))), GIVEN + VALUES + 'Ks\n')
        self.assertEqual(text(words_of(render(EXAMPLE, 'move', random.Random(seed)))), GIVEN + 'Ks\n')
        with self.assertRaises(ValueError):
            render(EXAMPLE, 'poem', random.Random(seed))

    def test_hidden_cards_leave_only_facts_to_go_by(self):
        pieces = render(EXAMPLE, 'worksheet', random.Random(example_order()), hidden=True)
        facts = FACTS.split('holds As\n')[1]
        self.assertEqual(text(words_of(pieces)), 'hand 3 score 24 41\n' + facts + FORECASTS + VALUES + 'Ks\n')
        self.assertEqual([p.kind for p in pieces], ['given'] * 8 + ['forecast'] * 3 + ['value'] * 3 + ['move'])
        with self.assertRaises(ValueError):
            render(EXAMPLE, 'values', random.Random(1), hidden=True)

    def test_without_melds_and_held_cards_it_says_none(self):
        written = text(words_of(render(every_word(), 'worksheet', random.Random(1))))
        self.assertIn('you Ac 2c 3c 7d\nmeld none\nholds none\n', written)
        self.assertIn('you Ac 2c 3c 7d\nmeld Ac 2c 3c\nholds Kc Ks\n', written)

    def test_points_are_rounded_and_at_least_minus_two_hundred(self):
        self.assertEqual(points([0.61, 0.60, 0.58, 0.05]), [0, -10, -30, -200])

    def test_every_word_is_in_the_vocabulary(self):
        self.assertEqual(len(VOCAB), len(set(VOCAB)))
        for fmt in FORMATS:
            for suits in map(''.join, itertools.permutations('cdhs')):
                words = words_of(render(every_word(), fmt, random.Random(1), suits))
                self.assertLessEqual(set(words), set(VOCAB))

    def test_swapped_suits_keep_facts_and_values(self):
        seed = example_order()
        plain = render(EXAMPLE, 'worksheet', random.Random(seed))
        for suits in map(''.join, itertools.permutations('cdhs')):
            swapped = render(EXAMPLE, 'worksheet', random.Random(seed), suits)
            to = dict(zip('cdhs', suits))
            for a, b in zip(plain, swapped, strict=True):
                expected = [w[0] + to[w[1]] if len(w) == 2 and w[1] in to else w for w in a.words]
                self.assertEqual(a.kind, b.kind)
                self.assertCountEqual(expected, b.words)
                if a.words[0] not in ('you', 'meld', 'holds'):
                    self.assertEqual(expected, b.words)
        # Clubs become hearts, diamonds spades, hearts clubs, spades diamonds; the cards are sorted afterwards.
        self.assertIn(
            'you 3h 5s 8d 9c 9h Tc Ts Jc Qc Kd Ks\nmeld 9c Tc Jc Qc\nholds Ad\nKd none 24\n8d threw 9d 12\nKs none 30\nready 7\nKd 45 5 2 0 0 40\n',
            text(words_of(render(EXAMPLE, 'worksheet', random.Random(seed), 'hscd'))),
        )
        with self.assertRaises(ValueError):
            render(EXAMPLE, 'worksheet', random.Random(seed), 'ccds')

    def test_half_a_line_and_a_wrong_seed_name_the_line(self):
        line = json.dumps(EXAMPLE)
        self.assertEqual(self.read(line + '\n' + line + '\n'), [EXAMPLE, EXAMPLE])
        self.assertEqual(self.read(json.dumps(every_word())), [every_word()])
        with self.assertRaisesRegex(ValueError, 'line 2'):
            self.read(line + '\n' + line[:100])
        with self.assertRaisesRegex(ValueError, 'line 2.*7000000'):
            self.read(json.dumps({**EXAMPLE, 'seed': 9_000_000}) + '\n' + line, 'choose')
        with self.assertRaisesRegex(ValueError, 'use'):
            self.read(line, 'final')

    def test_a_line_that_cannot_be_written_is_refused(self):
        for change in (
            lambda hand, sheet: hand.pop('steps'),
            lambda hand, sheet: hand.update(scores=[24]),
            lambda hand, sheet: hand.update(scores=[24, 200]),
            lambda hand, sheet: hand['steps'].append({}),
            lambda hand, sheet: hand['steps'].append({'saw': ['opp', '1x']}),
            lambda hand, sheet: hand['steps'].append({'saw': 'As'}),
            lambda hand, sheet: hand['steps'][-1].update(do=['3c']),
            lambda hand, sheet: sheet.pop('holds'),
            lambda hand, sheet: sheet['facts'].pop(),
            lambda hand, sheet: sheet['facts'][0].pop(),
            lambda hand, sheet: sheet.pop('forecasts'),
            lambda hand, sheet: sheet['forecasts'][0].pop(),
            lambda hand, sheet: sheet['chances'].__setitem__(0, float('nan')),
            lambda hand, sheet: sheet['judge']['chances'].pop(),
            lambda hand, sheet: sheet.pop('opponent'),
            lambda hand, sheet: sheet.pop('ready'),
            lambda hand, sheet: sheet.pop('really'),
            lambda hand, sheet: sheet['opponent'].pop(),
            lambda hand, sheet: sheet['opponent'].reverse(),
            lambda hand, sheet: sheet['opponent'][2].__setitem__(1, 'none'),
            lambda hand, sheet: sheet['opponent'][0].__setitem__(2, '101'),
            lambda hand, sheet: sheet['judge'].pop('opponent'),
        ):
            hand = judged()
            change(hand, hand['steps'][-1]['sheet'])
            with self.assertRaisesRegex(ValueError, 'line 2'):
                self.read(json.dumps(EXAMPLE) + '\n' + json.dumps(hand))

    def test_target_adds_to_one_and_sums_knocks(self):
        sheet = {'moves': [['knock', 'Ks'], ['Ks'], ['knock', 'Kd']], 'chances': [0.60, 0.58, 0.60]}
        target = move_target(sheet, 2)
        self.assertEqual(list(target), ['knock', 'Ks'])
        self.assertAlmostEqual(sum(target.values()), 1)
        # Two points less at temperature 2: 1 / e of the weight of each knock.
        self.assertAlmostEqual(target['knock'] / target['Ks'], 2 * 2.718281828459045)

    def test_prompts_end_with_the_hand(self):
        seed = example_order()
        self.assertEqual(prompts(EXAMPLE, 'worksheet', random.Random(seed)), [])
        for fmt in FORMATS:
            [(step, words)] = prompts(judged(), fmt, random.Random(seed))
            self.assertEqual(step, 5)
            self.assertEqual(text(words), GIVEN)
        [(_, words)] = prompts(judged(), 'worksheet', random.Random(seed), helped=True)
        self.assertEqual(text(words), GIVEN + FACTS)
        # A later sheet's prompt has the earlier sheets written out.
        hand = every_word()
        for fmt in FORMATS:
            whole = words_of(render(hand, fmt, random.Random(seed)))
            found = prompts(hand, fmt, random.Random(seed))
            self.assertEqual([step for step, _ in found], [5, 9])
            for _, words in found:
                self.assertEqual(words, whole[: len(words)])
                self.assertEqual(text(words).splitlines()[-1].split()[0], 'you')
                self.assertEqual(words[-1], '\n')

    def test_a_right_answer_has_only_true_lines(self):
        for hand in (judged(), every_word()):
            for fmt in FORMATS:
                whole = words_of(render(hand, fmt, random.Random(4)))
                for step, words in prompts(hand, fmt, random.Random(4)):
                    sheet = hand['steps'][step]['sheet']
                    candidates = len(sheet['moves'])
                    facts = candidates + 2 if fmt == 'worksheet' else 0
                    clues = len({m[-1] for m in sheet['moves']} & {c[0] for c in sheet['opponent']}) if fmt == 'worksheet' else 0
                    lines = facts + (clues + 1 if fmt == 'worksheet' else 0) + {'move': 0, 'values': 1, 'worksheet': 2}[fmt] * candidates + 1
                    rest = whole[len(words):]
                    ends = [i for i, word in enumerate(rest) if word == '\n']
                    answer = read_answer(rest[: ends[lines - 1] + 1], sheet, fmt)
                    self.assertEqual(answer.move, hand['steps'][step]['do'])
                    self.assertEqual(answer.lost, 0)
                    self.assertEqual((answer.lines, answer.true_lines), (facts, facts))
                    self.assertEqual((answer.clues, answer.true_clues), (clues, clues))
                    written = {c[0]: int(c[-1]) for c in sheet['opponent']} | {'ready': sheet['ready']}
                    self.assertEqual(answer.chances, written if fmt == 'worksheet' else {})
                    values = dict(zip(map(' '.join, sheet['moves']), points(sheet['chances'])))
                    self.assertEqual(answer.values, values if fmt != 'move' else {})
                    forecasts = dict(zip(map(' '.join, sheet['moves']), map(tuple, sheet['forecasts'])))
                    self.assertEqual(answer.forecasts, forecasts if fmt == 'worksheet' else {})

    def test_any_legal_move_may_be_a_candidate(self):
        sheet = judged()['steps'][-1]['sheet']
        answer = read_answer(split('3c 52 4 1 0 0 47\n3c 40 13 15\n3c -2\nKd\n'), sheet, 'worksheet')
        self.assertEqual((answer.lines, answer.true_lines, answer.values), (1, 1, {'3c': -2}))
        self.assertEqual(answer.forecasts, {'3c': (40, 13, 15)})
        self.assertEqual(answer.move, ['Kd'])
        self.assertAlmostEqual(answer.lost, 1)

    def test_one_wrong_number_makes_one_line_false(self):
        sheet = judged()['steps'][-1]['sheet']
        for right, wrong in (
            (EIGHT, '8s 47 6 4 0 0 40'), ('holds As', 'holds none'), ('meld 9h Th Jh Qh', 'meld 9h Th Jh'),
            (EIGHT, '8s 47 6 4 0 0'), (EIGHT, 'Ks 45 5 2 0 0 40'), ('holds As', 'meld 9h Th Jh Qh'),
        ):
            answer = read_answer(split(FACTS.replace(right, wrong) + FORECASTS + VALUES + 'Ks\n'), sheet, 'worksheet')
            self.assertEqual((answer.lines, answer.true_lines), (5, 4), wrong)
            self.assertEqual((answer.move, answer.lost), (['Ks'], 0))

    def test_a_clue_is_true_whatever_its_chance(self):
        sheet = judged()['steps'][-1]['sheet']
        for right, wrong, true in (
            ('8s threw 9s 12', '8s threw 9s 80', 3), ('8s threw 9s 12', '8s took 9s 12', 2), ('Ks none 24', 'Ks threw 9s 24', 2),
            ('8s threw 9s 12', 'Ks none 24', 2), ('8s threw 9s 12', '8s threw 9s', 2), ('Kd none 30', 'As none 30', 2),
        ):
            answer = read_answer(split(FACTS.replace(right, wrong) + FORECASTS + VALUES + 'Ks\n'), sheet, 'worksheet')
            self.assertEqual((answer.clues, answer.true_clues), (3, true), wrong)
            self.assertEqual((answer.lines, answer.true_lines, answer.move), (5, 5, ['Ks']), wrong)

    def test_what_the_opponent_really_holds_is_never_written(self):
        hand = judged()
        plain = [words_of(render(hand, fmt, random.Random(1))) for fmt in FORMATS]
        hand['steps'][-1]['sheet']['really'] = {'hand': ['2c', '2d'], 'uses': ['8s'], 'ready': True}
        self.assertEqual([words_of(render(hand, fmt, random.Random(1))) for fmt in FORMATS], plain)

    def test_a_card_thrown_by_two_moves_has_one_line(self):
        sheet = {'moves': [['Kd'], ['knock', 'Kd']], 'facts': [[5, 1, 1, 1, 1, 5]] * 2, 'forecasts': [[50, 9, 9]] * 2, 'chances': [0.5, 0.5],
                 'hand': ['Kd'], 'melds': [], 'holds': [], 'opponent': [['Kd', 'none', '30']], 'ready': 7}
        hand = {**EXAMPLE, 'steps': [{'do': ['Kd'], 'sheet': sheet}]}
        self.assertEqual(text(words_of(render(hand, 'worksheet', random.Random(1)))).count('Kd none 30\n'), 1)

    def test_a_positive_value_is_a_wrong_value_and_not_a_fact(self):
        sheet = judged()['steps'][-1]['sheet']
        wrong = VALUES.replace('Ks 0', 'Ks 5')
        for fmt, before, facts in (('values', '', 0), ('worksheet', FACTS, 5)):
            answer = read_answer(split(before + wrong + 'Ks\n'), sheet, fmt)
            self.assertEqual((answer.move, answer.lost), (['Ks'], 0), fmt)
            self.assertEqual((answer.lines, answer.true_lines), (facts, facts), fmt)
            self.assertEqual(answer.values, {'Ks': 5, '8s': -30, 'Kd': -10}, fmt)

    def test_nonsense_loses_as_much_as_the_worst_move(self):
        sheet = judged()['steps'][-1]['sheet']
        for fmt in FORMATS:
            for nonsense in (
                [], ['\n'], ['\n', '\n'], split('As\n'), split('Ks Ks\n'), split('knock Ks\n'), split('knock\n'),
                split('Ks\nKs\n'), split('Ks 0\n'), split('-3 45\n'), split('meld\n'), split('hand hand\n'),
                ['Ks'], split(FACTS + FORECASTS + VALUES), split(FACTS + FORECASTS + VALUES) + ['Ks'], ['Ks', '\n', 'Kd'], ['²', '1_0', '\n'],
            ):
                answer = read_answer(nonsense, sheet, fmt)
                self.assertIsNone(answer.move, nonsense)
                self.assertAlmostEqual(answer.lost, 21)
        # Lines that the format does not have.
        self.assertIsNone(read_answer(split(VALUES + 'Ks\n'), sheet, 'move').move)
        self.assertIsNone(read_answer(split(FACTS + 'Ks\n'), sheet, 'values').move)

    def test_worsen_cuts_a_positive_value(self):
        answer = split(FACTS + FORECASTS + VALUES.replace('Ks 0', 'Ks 5') + 'Ks\n')
        self.assertEqual(text(worsen(answer, ['8s'], 'useful')), FACTS.replace(EIGHT, '8s 47 0 4 0 0 41'))

    def test_worsen_changes_one_number_and_cuts_the_values(self):
        answer = split(FACTS + FORECASTS + VALUES + 'Ks\n')
        for fact, line in (
            ('deadwood', '8s 67 6 4 0 0 41'), ('useful', '8s 47 0 4 0 0 41'), ('danger', '8s 47 6 6 0 0 41'),
            ('next', '8s 47 6 4 0 0 61'),
        ):
            self.assertEqual(text(worsen(answer, ['8s'], fact)), FACTS.replace(EIGHT, line))
        self.assertEqual(text(worsen(answer, ['8s'], 'chance')), FACTS.replace('8s threw 9s 12', '8s threw 9s 95'))
        self.assertEqual(text(worsen(answer, ['knock', 'Kd'], 'chance')), FACTS.replace('Kd none 30', 'Kd none 95'))
        with self.assertRaises(ValueError):
            worsen(answer, ['stock'], 'chance')
        self.assertEqual(answer, split(FACTS + FORECASTS + VALUES + 'Ks\n'))
        high = worsen(split('knock Ks 85 5 2 9 3 80\nKs 85 5 2 9 3 80\nKs 0\n'), ['knock', 'Ks'], 'deadwood')
        self.assertEqual(text(high), 'knock Ks 99 5 2 9 3 80\nKs 85 5 2 9 3 80\n')
        for fact, line in (('knock', 'Ks 85 5 2 0 3 80'), ('gin', 'Ks 85 5 2 9 0 80')):
            self.assertEqual(text(worsen(split('Ks 85 5 2 9 3 80\nKs 0\n'), ['Ks'], fact)), line + '\n')
        # Behind a prompt with an earlier sheet, only the last sheet changes.
        twice = split(GIVEN + FACTS + FORECASTS + VALUES + 'Ks\n' + GIVEN + FACTS + FORECASTS + VALUES)
        self.assertEqual(
            text(worsen(twice, ['Kd'], 'useful')),
            GIVEN + FACTS + FORECASTS + VALUES + 'Ks\n' + GIVEN + FACTS.replace('Kd 45 5 2', 'Kd 45 0 2'),
        )
        for move, fact in ((['3c'], 'danger'), (['Ks'], 'luck')):
            with self.assertRaises(ValueError):
                worsen(answer, move, fact)


if __name__ == '__main__':
    unittest.main()
