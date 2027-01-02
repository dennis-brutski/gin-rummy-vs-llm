"""The texts a model learns to play from, with a worksheet before each move, and the check of what it wrote.

Standard library only. A text is a list of words of `VOCAB`; every line ends with the word '\\n', the last one too, so
a model's answer is finished when it has written its move and '\\n'.
"""

import json
import math
import random
from collections import Counter
from dataclasses import dataclass

from gin_train.data import RANGES

# `move`: only the move. `values`: each candidate's value first. `worksheet`: facts, what the opponent may want,
# forecasts, values, then the move.
FORMATS = ('move', 'values', 'worksheet')
# The facts of a candidate, in the order they are written. The last three look at the next card it draws: how many
# cards let it knock or give gin, and the average deadwood after it.
FACTS = ('deadwood', 'useful', 'danger', 'knock', 'gin', 'next')
# What each fact becomes when it is made worse; None: 20 more, at most 99.
_WORSE = {'deadwood': None, 'useful': '0', 'danger': '6', 'knock': '0', 'gin': '0', 'next': None}
# What the opponent did with a card: it still holds one it took.
CLUES = ('took', 'threw', 'refused')
# How the hand ends after a candidate: the percentage won, and the average points when it is won and when it is lost.
FORECAST = ('won', 'gain', 'loss')

RANKS = 'A23456789TJQK'
SUITS = 'cdhs'
LOWEST = -200  # tenths of a point

_CARDS = [rank + suit for rank in RANKS for suit in SUITS]
_ORDER = {card: i for i, card in enumerate(_CARDS)}
_COUNTS = [str(n) for n in range(200)]
_BELOW = [str(n) for n in range(-1, LOWEST - 1, -1)]
_NUMBERS = {*_COUNTS, *_BELOW}

VOCAB: list[str] = [
    *_CARDS, *_COUNTS, *_BELOW, '+', '\n',
    'hand', 'score', 'up', 'opp', 'take', 'stock', 'pass', 'you', 'meld', 'holds', 'none', 'knock', 'gin',
    *CLUES, 'ready',
]
_WORDS = set(VOCAB)


@dataclass
class Piece:
    """One line of a text, with its '\\n'."""

    words: list[str]
    kind: str  # 'given' (not learned), 'word', 'fact', 'clue', 'forecast', 'value', 'move'


@dataclass
class Answer:
    """What a model wrote for one sheet."""

    move: list[str] | None  # None: no legal move
    lost: float  # points; for None the worst legal move's
    lines: int  # fact lines written
    true_lines: int
    clues: int  # lines about cards the opponent may want
    true_clues: int  # those with exactly the right clues, whatever the chance
    chances: dict[str, int]  # a card, or 'ready' -> its chance in percent
    values: dict[str, int]  # ' '.join(move) -> value, in tenths of a point
    forecasts: dict[str, tuple[int, ...]]  # ' '.join(move) -> its FORECAST


# Reading the hands.


def _need(condition: bool, problem: str) -> None:
    if not condition:
        raise ValueError(problem)


def _check_words(words: object) -> None:
    _need(isinstance(words, list) and len(words) > 0, f'{words!r} is not a list of words')
    for word in words:
        _need(isinstance(word, str) and word in _WORDS, f'{word!r} is not a word of a text')


def _check_cards(cards: object) -> None:
    _need(isinstance(cards, list), f'{cards!r} is not a list of cards')
    for card in cards:
        _need(isinstance(card, str) and card in _ORDER, f'{card!r} is not a card')


def _check_moves(of: dict) -> None:
    moves, facts, forecasts, chances = of['moves'], of['facts'], of['forecasts'], of['chances']
    _need(
        len(moves) == len(facts) == len(forecasts) == len(chances) > 0,
        'moves, facts, forecasts and chances do not match',
    )
    for move, numbers, forecast, chance in zip(moves, facts, forecasts, chances):
        _check_words(move)
        _need(len(numbers) == len(FACTS), f'{" ".join(move)} has {len(numbers)} facts, not {len(FACTS)}')
        _need(len(forecast) == len(FORECAST), f'{" ".join(move)} has {len(forecast)} forecast numbers')
        _check_words([str(n) for n in (*numbers, *forecast)])
        _need(math.isfinite(chance), f'{" ".join(move)} has the chance {chance}')


def _check_opponent(of: dict) -> None:
    """One line for each different card that the moves throw: the card, its clues, the chance."""
    _need([line[0] for line in of['opponent']] == list(dict.fromkeys(_thrown(of['moves']))), 'opponent does not fit the moves')
    for card, *clues, chance in of['opponent']:
        _check_cards([card, *clues[1::2]])
        _need(clues == ['none'] or len(clues) % 2 == 0 and {*clues[::2]} <= {*CLUES}, f'{clues} are not clues about {card}')
        _need(chance in _COUNTS[:101], f'{card} has the chance {chance!r}')


def _thrown(moves: list[list[str]]) -> list[str]:
    return [move[-1] for move in moves if move[-1] in _ORDER]


def _check_hand(hand: dict) -> None:
    _need(len(hand['scores']) == 2, 'not two scores')
    _check_words([str(n) for n in (hand['hand'], *hand['scores'])])
    for step in hand['steps']:
        _need(('saw' in step) != ('do' in step), 'a step is neither saw nor do')
        _check_words(step['saw'] if 'saw' in step else step['do'])
        if 'sheet' not in step:
            continue
        sheet = step['sheet']
        for cards in (sheet['hand'], sheet['holds'], *sheet['melds']):
            _check_cards(cards)
        _check_moves(sheet)
        _check_opponent(sheet)
        _need(str(sheet['ready']) in _COUNTS[:101], f'ready is {sheet["ready"]!r}')
        _need(step.get('do') in sheet['moves'], 'the move is not one of the candidates')
        if 'judge' in sheet:
            _check_moves(sheet['judge'])
            _check_opponent(sheet['judge'])
            _check_cards(sheet['really']['uses'])


def read_hands(path: str, use: str) -> list[dict]:
    """The hands of the file at `path`, blank lines skipped.

    Raises `ValueError` naming the line for one that is cut off or cannot be written as a text, and for a seed outside
    the range of `use` (`train` or `choose`).
    """
    if use not in ('train', 'choose'):
        raise ValueError(f'use must be train or choose, not {use!r}')
    low, high = RANGES[use]
    hands = []
    with open(path, encoding='utf-8', errors='replace') as f:
        for number, line in enumerate(f, start=1):
            if not line.strip():
                continue
            where = f'{path} line {number}'
            try:
                hand = json.loads(line)
            except json.JSONDecodeError:
                raise ValueError(f'{where}: not JSON') from None
            if not isinstance(hand, dict):
                raise ValueError(f'{where}: not a JSON object')
            seed = hand.get('seed')
            if not isinstance(seed, int) or not low <= seed < high:
                raise ValueError(f'{where}: seed {seed} is outside {low}–{high - 1} for {use}')
            try:
                _check_hand(hand)
            except KeyError as e:
                raise ValueError(f'{where}: no {e.args[0]}') from None
            except (AttributeError, TypeError, ValueError) as e:
                raise ValueError(f'{where}: {e}') from None
            hands.append(hand)
    return hands


# Writing the texts.


def points(chances: list[float]) -> list[int]:
    """Each chance in tenths of a percentage point below the best one, which is 0; at least -200.

    In whole points the best two moves of every third decision would have the same value.
    """
    best = max(chances)
    return [max(LOWEST, round(1000 * (chance - best))) for chance in chances]


def _swapped(value, suits: dict[str, str]):
    """`value`, a hand or a part of one, with every card's suit replaced."""
    if isinstance(value, str):
        return value[0] + suits[value[1]] if value in _ORDER else value
    if isinstance(value, list):
        return [_swapped(v, suits) for v in value]
    if isinstance(value, dict):
        return {k: _swapped(v, suits) for k, v in value.items()}
    return value


def _cards_line(name: str, cards: list[str]) -> list[str]:
    return [name, *(sorted(cards, key=_ORDER.__getitem__) or ['none']), '\n']


def _card_facts(sheet: dict) -> list[list[str]]:
    """The `meld` lines and the `holds` line."""
    return [_cards_line('meld', meld) for meld in sheet['melds'] or [[]]] + [_cards_line('holds', sheet['holds'])]


def _move_lines(of: dict, what: str) -> list[list[str]]:
    """The line with the `what` (`facts` or `forecasts`) of each move of a sheet or a judge."""
    return [[*move, *map(str, numbers), '\n'] for move, numbers in zip(of['moves'], of[what])]


def _opponent_lines(sheet: dict, order: list[int]) -> list[list[str]]:
    """What the opponent may want: a line for each card thrown, in the `order` of the moves, and how near it is to knocking."""
    of = {line[0]: line for line in sheet['opponent']}
    cards = dict.fromkeys(_thrown([sheet['moves'][i] for i in order]))
    return [[*of[card], '\n'] for card in cards] + [['ready', str(sheet['ready']), '\n']]


def _start(hand: dict) -> Piece:
    return Piece(['hand', str(hand['hand']), 'score', *map(str, hand['scores']), '\n'], 'given')


def _step(step: dict, fmt: str, rng: random.Random, hidden: bool = False) -> list[Piece]:
    """The lines of one step; those of a sheet start with the given `you` line.

    `hidden` leaves out all cards seen: a sheet then starts with what the opponent may want and the candidates' facts, which are given.
    """
    if hidden and 'sheet' not in step:
        return []
    if 'saw' in step:
        return [Piece([*step['saw'], '\n'], 'given')]
    move = [*step['do'], '\n']
    if 'sheet' not in step:
        return [Piece(move, 'word')]
    sheet = step['sheet']
    # Drawn for every format, so that the same rng gives all three the same order.
    order = list(range(len(sheet['moves'])))
    rng.shuffle(order)
    pieces = [] if hidden else [Piece(_cards_line('you', sheet['hand']), 'given')]
    if fmt == 'worksheet':
        if not hidden:
            pieces += [Piece(line, 'fact') for line in _card_facts(sheet)]
        pieces += [Piece(line, 'given' if hidden else 'clue') for line in _opponent_lines(sheet, order)]
        for what, kind in (('facts', 'given' if hidden else 'fact'), ('forecasts', 'forecast')):
            lines = _move_lines(sheet, what)
            pieces += [Piece(lines[i], kind) for i in order]
    if fmt != 'move':
        values = points(sheet['chances'])
        pieces += [Piece([*sheet['moves'][i], str(values[i]), '\n'], 'value') for i in order]
    return [*pieces, Piece(move, 'move')]


def _check_format(fmt: str) -> None:
    if fmt not in FORMATS:
        raise ValueError(f'the format must be one of {", ".join(FORMATS)}, not {fmt!r}')


def render(hand: dict, fmt: str, rng: random.Random, suits: str = SUITS, hidden: bool = False) -> list[Piece]:
    """The hand as a text, one piece for each line.

    `suits` names what clubs, diamonds, hearts and spades become. `rng` orders the candidates of each sheet.
    `hidden`, only for worksheets, leaves out the cards, so that forecasts and values can only come from the facts.
    """
    _check_format(fmt)
    if hidden and fmt != 'worksheet':
        raise ValueError(f'only a worksheet has facts to go by without the cards, not {fmt!r}')
    if sorted(suits) != sorted(SUITS):
        raise ValueError(f'suits must be {SUITS} in some order, not {suits!r}')
    hand = _swapped(hand, dict(zip(SUITS, suits)))
    return [_start(hand), *(piece for step in hand['steps'] for piece in _step(step, fmt, rng, hidden))]


def text(words: list[str]) -> str:
    """The words as people read them: spaces between words, none around '\\n'."""
    return '\n'.join(line.strip(' ') for line in ' '.join(words).split('\n'))


def move_target(sheet: dict, temperature: float) -> dict[str, float]:
    """The probability of each first word of a move: the softmax of the candidates' points over `temperature`."""
    best = max(sheet['chances'])
    weights = [math.exp(100 * (chance - best) / temperature) for chance in sheet['chances']]
    target: dict[str, float] = {}
    for move, weight in zip(sheet['moves'], weights):
        target[move[0]] = target.get(move[0], 0.0) + weight / sum(weights)
    return target


def prompts(hand: dict, fmt: str, rng: random.Random, helped: bool = False) -> list[tuple[int, list[str]]]:
    """For each sheet with `judge`: its place in `steps` and all words before the answer.

    Earlier sheets are written out correctly; the last line is `you …`. `helped` also gives the facts and what the
    opponent may want, as the engine and the guess network know them: the model goes on with the forecasts.
    """
    _check_format(fmt)
    found = []
    words = list(_start(hand).words)
    for place, step in enumerate(hand['steps']):
        pieces = _step(step, fmt, rng)
        if 'judge' in step.get('sheet', {}):
            ready = [p.words for p in pieces[1:] if helped and p.kind in ('fact', 'clue')]
            found.append((place, sum(ready, words + pieces[0].words)))
        for piece in pieces:
            words += piece.words
    return found


# Checking an answer.


def _lines(words: list[str]) -> tuple[list[list[str]], list[str]]:
    """The finished lines, each with its '\\n', and the words after the last one."""
    lines, line = [], []
    for word in words:
        line.append(word)
        if word == '\n':
            lines.append(line)
            line = []
    return lines, line


def _kind(line: list[str]) -> str:
    """What a model's line looks like, right or wrong: 'fact', 'clue', 'forecast', 'value' or 'move'."""
    if line[0] == 'ready' or line[0] in _ORDER and line[1] in (*CLUES, 'none'):
        return 'clue'
    if line[0] in ('meld', 'holds'):
        return 'fact'
    numbers = sum(word in _NUMBERS for word in line)
    if numbers == 0:
        return 'move'
    at_end = next((i for i, word in enumerate(reversed(line[:-1])) if word not in _NUMBERS), len(line) - 1)
    if numbers == at_end < len(line) - 1:
        return {1: 'value', len(FORECAST): 'forecast'}.get(numbers, 'fact')
    return 'fact'


# The lines each format has before the move.
_BEFORE_MOVE = {'move': (), 'values': ('value',), 'worksheet': ('fact', 'clue', 'forecast', 'value')}


def read_answer(words: list[str], sheet: dict, fmt: str) -> Answer:
    """What a model's answer to `sheet` is worth, compared with the sheet's `judge`. Never raises for any words.

    The answer ends with its move and '\\n'. It has no legal move if that line is missing, unfinished or illegal, or if
    a line before it is one the format does not have. A fact line that is written again is false.
    """
    _check_format(fmt)
    judge = sheet['judge']
    lines, unfinished = _lines(words)
    kinds = [_kind(line) for line in lines]

    true = Counter(map(tuple, _card_facts(sheet) + _move_lines(judge, 'facts')))
    facts = [tuple(line) for line, kind in zip(lines, kinds) if kind == 'fact']
    # Each true line counts once.
    true_lines = (Counter(facts) & true).total()

    # The clues of a line without its chance, which is an estimate; `ready` has none.
    clues = [tuple(line[:-2]) for line, kind in zip(lines, kinds) if kind == 'clue' and line[0] != 'ready']
    true_clues = (Counter(clues) & Counter(tuple(line[:-1]) for line in judge['opponent'])).total()
    chances: dict[str, int] = {}
    for line, kind in zip(lines, kinds):
        if kind == 'clue' and line[-2] in _COUNTS[:101]:
            chances.setdefault(line[0], int(line[-2]))

    values: dict[str, int] = {}
    forecasts: dict[str, tuple[int, ...]] = {}
    for line, kind in zip(lines, kinds):
        if kind == 'value' and line[:-2] in judge['moves']:
            values.setdefault(' '.join(line[:-2]), int(line[-2]))
        move, numbers = line[: -1 - len(FORECAST)], line[-1 - len(FORECAST) : -1]
        if kind == 'forecast' and move in judge['moves']:
            forecasts.setdefault(' '.join(move), tuple(map(int, numbers)))

    move, chance = None, min(judge['chances'])
    if lines and not unfinished and all(kind in _BEFORE_MOVE[fmt] for kind in kinds[:-1]):
        last = lines[-1][:-1]
        if last in judge['moves']:
            move, chance = last, judge['chances'][judge['moves'].index(last)]
    return Answer(move, 100 * (max(judge['chances']) - chance), len(facts), true_lines, len(clues), true_clues, chances, values, forecasts)


def worsen(words: list[str], move: list[str], fact: str) -> list[str]:
    """`words` with one fact of the candidate `move` made worse, cut after the last fact line.

    `deadwood` and `next` get 20 more (at most 99), `useful`, `knock` and `gin` become 0, `danger` 6.
    `chance`, that the opponent can use the card, gets at least 95. Only the last
    sheet changes if there is a prompt before it. Raises `ValueError` if it has no fact line of `move`, or for
    `chance` no line about its card.
    """
    if fact not in (*FACTS, 'chance'):
        raise ValueError(f'the fact must be one of {", ".join(FACTS)} or chance, not {fact!r}')
    lines, _ = _lines(words)
    start = max((i + 1 for i, line in enumerate(lines) if line[0] == 'you'), default=0)
    places = [i for i in range(start, len(lines)) if _kind(lines[i]) == 'fact']
    if fact == 'chance':
        for i in range(start, len(lines)):
            line = lines[i]
            if places and _kind(line) == 'clue' and line[0] == move[-1] and line[-2] in _COUNTS:
                lines[i] = [*line[:-2], str(max(95, int(line[-2]))), '\n']
                return [word for line in lines[: max(i, places[-1]) + 1] for word in line]
        raise ValueError(f'no line about the card of {" ".join(move)}')
    for i in places:
        line = lines[i]
        numbers = line[len(move) : -1]
        if line[: len(move)] == move and len(numbers) == len(FACTS) and all(n in _COUNTS for n in numbers):
            at = FACTS.index(fact)
            numbers[at] = _WORSE[fact] or str(min(99, int(numbers[at]) + 20))
            lines[i] = [*move, *numbers, '\n']
            return [word for line in lines[: places[-1] + 1] for word in line]
    raise ValueError(f'no fact line of {" ".join(move)}')
