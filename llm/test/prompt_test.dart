import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:test/test.dart';

/// Seat 0 has taken the upcard and must discard from 11 cards.
GameState _discardPhase(int seed) {
  final s = newGame(seed);
  return apply(s, legalActions(s).whereType<TakeUpcard>().single);
}

/// Seat 1 has taken the upcard and discarded another card; seat 0 to draw.
GameState _opponentTook(int seed) {
  var s = apply(newGame(seed), const PassUpcard());
  final upcard = s.discardPile.last;
  s = apply(s, TakeUpcard(upcard));
  return apply(s, legalActions(s).whereType<Discard>().first);
}

Prompt _prompt(
  GameState s, {
  AnswerMode mode = AnswerMode.jsonAction,
  int shuffleSeed = 1,
  String? retryError,
}) => buildPrompt(
  viewFor(s, s.turn),
  legalActions(s),
  mode: mode,
  shuffleSeed: shuffleSeed,
  retryError: retryError,
);

/// How many moves `Recent moves` shows.
const _recentMovesShown = 6;

void main() {
  test('system is the primer', () {
    expect(_prompt(newGame(5)).system, rulesPrimer);
    expect(rulesPrimer, startsWith('You are playing gin rummy'));
    expect(promptVersion, 'v3');
  });

  test('answer modes have fixed wire names', () {
    expect(AnswerMode.values.map((m) => m.wire), [
      'json_action',
      'json_reason',
      'score',
    ]);
  });

  test('shows own hand sorted, never the opponent\'s cards', () {
    final s = newGame(5);
    final user = _prompt(s).user;
    final sorted = List.of(s.hands[0])
      ..sort(
        (a, b) => a.suit.index != b.suit.index
            ? a.suit.index - b.suit.index
            : a.rank - b.rank,
      );
    expect(user, contains('Your hand (10): ${sorted.join(' ')}\n'));
    final upcard = s.discardPile.last;
    for (final c in s.hands[1]) {
      if (c == upcard) continue;
      expect(user, isNot(matches(RegExp('(^|[\\s(])$c(\$|[\\s).,])'))));
    }
  });

  test('view layout', () {
    final s = newGame(5);
    final user = _prompt(s).user;
    final upcard = s.discardPile.last;
    expect(
      user,
      startsWith(
        'Hand 1. Score: you 0, opponent 0. Game to 100.\n'
        'Your hand (10): ',
      ),
    );
    expect(
      user,
      contains(
        'Discard pile (1 card, top card last): $upcard. '
        'Stock: ${s.stock.length} cards.\n',
      ),
    );
    expect(user, contains('\nLegal moves:\n'));
  });

  test('empty discard pile', () {
    final s = _discardPhase(5);
    expect(
      _prompt(s).user,
      contains('The discard pile is empty. Stock: ${s.stock.length} cards.\n'),
    );
  });

  test('shows the whole discard pile, top card last', () {
    var s = newGame(5);
    s = apply(s, const PassUpcard());
    s = apply(s, const PassUpcard());
    s = apply(s, const DrawStock());
    s = apply(s, legalActions(s).whereType<Discard>().first);
    expect(s.discardPile, hasLength(2));
    expect(
      _prompt(s).user,
      contains(
        'Discard pile (2 cards, top card last): ${s.discardPile.join(' ')}. '
        'Stock: ${s.stock.length} cards.\n',
      ),
    );
  });

  test('lists a card the opponent took', () {
    final upcard = newGame(5).discardPile.last;
    expect(
      _prompt(_opponentTook(5)).user,
      contains('\nOpponent took and still holds: $upcard.\n'),
    );
  });

  test('lists the cards the opponent took sorted like the hand', () {
    var s = _opponentTook(5);
    final first = newGame(5).discardPile.last;
    // Seat 0 throws a card that sorts before the first one; seat 1 takes it.
    s = apply(s, const DrawStock());
    final second = s.hands[0].firstWhere(
      (c) => c.suit.index < first.suit.index,
    );
    s = apply(s, Discard(second));
    s = apply(s, TakeDiscard(second));
    s = apply(
      s,
      legalActions(s).whereType<Discard>().firstWhere((a) => a.card != first),
    );
    expect(
      _prompt(s).user,
      contains('\nOpponent took and still holds: $second $first.\n'),
    );
  });

  test('a card the opponent threw again is not listed', () {
    final upcard = newGame(5).discardPile.last;
    var s = _opponentTook(5);
    s = apply(s, const DrawStock());
    s = apply(s, legalActions(s).whereType<Discard>().first);
    s = apply(s, const DrawStock());
    s = apply(s, Discard(upcard));
    expect(
      _prompt(s).user,
      contains('\nOpponent took and still holds: nothing.\n'),
    );
  });

  test('at the start the opponent has thrown and refused nothing', () {
    expect(
      _prompt(newGame(5)).user,
      contains(
        '\nOpponent took and still holds: nothing.\n'
        'Opponent threw: nothing.\n'
        'Opponent refused: nothing.\n'
        'Recent moves: none yet.\n',
      ),
    );
  });

  test('lists every card the opponent threw in play order, kept past the '
      'recent moves', () {
    final upcard = newGame(5).discardPile.last;
    var s = _opponentTook(5);
    final thrown = [(s.history.last.action as Discard).card];
    // Both seats draw from the stock and throw; the opponent keeps the upcard.
    for (var turn = 0; turn < 4; turn++) {
      s = apply(s, const DrawStock()); // seat 0
      s = apply(s, legalActions(s).whereType<Discard>().first);
      s = apply(s, const DrawStock()); // seat 1
      final discard = legalActions(
        s,
      ).whereType<Discard>().lastWhere((a) => a.card != upcard);
      thrown.add(discard.card);
      s = apply(s, discard);
    }
    expect(s.turn, 0);
    expect(s.history.length, greaterThan(_recentMovesShown + 3));
    final user = _prompt(s).user;
    expect(
      user,
      contains(
        '\nOpponent took and still holds: $upcard.\n'
        'Opponent threw: ${thrown.join(' ')}.\n',
      ),
    );
    expect(user, isNot(contains('- opponent: discard ${thrown.first}\n')));
  });

  test('lists the passed upcard and a refused discard, oldest first, never '
      'our own', () {
    var s = newGame(5);
    final upcard = s.discardPile.last;
    s = apply(s, const PassUpcard()); // seat 0, the opponent of seat 1
    s = apply(s, const PassUpcard()); // seat 1
    s = apply(s, const DrawStock()); // seat 0: nothing on offer
    s = apply(s, legalActions(s).whereType<Discard>().first);
    final theirs = s.discardPile.last;
    s = apply(s, const DrawStock()); // seat 1 refuses theirs
    s = apply(s, legalActions(s).whereType<Discard>().first);
    final ours = s.discardPile.last;
    s = apply(s, const DrawStock()); // seat 0 refuses ours
    s = apply(s, legalActions(s).whereType<Discard>().first);
    expect(s.turn, 1);
    final user = _prompt(s).user;
    expect(user, contains('\nOpponent refused: $upcard $ours.\n'));
    expect(user, contains('\nOpponent threw: $theirs ${s.discardPile.last}.\n'));
  });

  test('lists the upcard the opponent passed after we passed it', () {
    var s = newGame(5);
    final upcard = s.discardPile.last;
    s = apply(s, const PassUpcard()); // seat 0
    s = apply(s, const PassUpcard()); // seat 1, the opponent of seat 0
    s = apply(s, const DrawStock()); // seat 0
    expect(s.turn, 0);
    expect(_prompt(s).user, contains('\nOpponent refused: $upcard.\n'));
  });

  test('never shows a hidden card', () {
    for (var seed = 1; seed <= 20; seed++) {
      final random = Random(seed);
      var s = newGame(seed);
      while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
        final user = _prompt(s).user;
        final known = knownOpponentCards(viewFor(s, s.turn));
        for (final c in [...s.hands[1 - s.turn], ...s.stock]) {
          if (known.contains(c)) continue;
          expect(user, isNot(matches(RegExp('(^|[\\s(])$c(\$|[\\s).,])'))));
        }
        final legal = legalActions(s);
        s = apply(s, legal[random.nextInt(legal.length)]);
      }
    }
  });

  test('the short form has no rules and the same user message', () {
    final s = newGame(5);
    final v = viewFor(s, s.turn);
    final legal = legalActions(s);
    Prompt build(bool withRules) => buildPrompt(
      v,
      legal,
      mode: AnswerMode.score,
      shuffleSeed: 1,
      withRules: withRules,
    );
    expect(build(false).system, '');
    expect(build(false).user, build(true).user);
    expect(promptVersionFor(withRules: true), 'v3');
    expect(promptVersionFor(withRules: false), 'v3-short');
  });

  test('no recent moves yet', () {
    expect(
      _prompt(newGame(5)).user,
      contains(
        'Recent moves: none yet.\n'
        'Your turn: take or pass the face-up card.\n',
      ),
    );
  });

  test('recent moves show the last 6, you and opponent, oldest first', () {
    var s = newGame(5);
    s = apply(s, const PassUpcard()); // seat 0
    s = apply(s, const PassUpcard()); // seat 1
    s = apply(s, const DrawStock()); // seat 0
    s = apply(s, legalActions(s).whereType<Discard>().first); // seat 0
    s = apply(s, const DrawStock()); // seat 1
    s = apply(s, legalActions(s).whereType<Discard>().first); // seat 1
    s = apply(s, const DrawStock()); // seat 0
    expect(s.turn, 0);
    final h = s.history;
    expect(h, hasLength(7));
    final who = ['you', 'opponent'];
    final expected = [
      'Recent moves, oldest first:',
      for (final e in h.sublist(1)) '- ${who[e.seat]}: ${e.action.id}',
      'Your turn: discard.',
    ].join('\n');
    expect(_prompt(s).user, contains(expected));
  });

  test('same seed, same order; different seed, other order', () {
    final s = _discardPhase(5);
    expect(s.hands[0], hasLength(11));
    expect(_prompt(s, shuffleSeed: 1).order, _prompt(s, shuffleSeed: 1).order);
    final orders = {
      for (var seed = 1; seed <= 20; seed++)
        _prompt(s, shuffleSeed: seed).order.join('|'),
    };
    expect(orders.length, greaterThanOrEqualTo(2));
  });

  test('letters match order', () {
    final s = _discardPhase(5);
    final legal = legalActions(s);
    final p = _prompt(s, shuffleSeed: 7);
    expect(p.order.toSet(), legal.toSet());
    expect(p.order, hasLength(legal.length));
    for (var i = 0; i < p.order.length; i++) {
      final letter = String.fromCharCode('A'.codeUnitAt(0) + i);
      expect(p.user, contains('\n$letter) ${p.order[i].id}\n'));
    }
  });

  test('no engine hints', () {
    final hint = RegExp(
      r'\b(deadwood|melds?|runs?|sets?|can knock)\b',
      caseSensitive: false,
    );
    for (var seed = 1; seed <= 10; seed++) {
      for (final s in [
        newGame(seed),
        _discardPhase(seed),
        _opponentTook(seed),
      ]) {
        for (final mode in AnswerMode.values) {
          final user = _prompt(s, mode: mode, retryError: 'bad').user;
          expect(hint.hasMatch(user), isFalse, reason: user);
        }
      }
    }
  });

  test('upcard prompt', () {
    final s = newGame(5);
    final upcard = s.discardPile.last;
    final user = _prompt(s).user;
    expect(user, contains('Your turn: take or pass the face-up card.\n'));
    expect(user, matches(RegExp('\\n[A-B]\\) take upcard $upcard\\n')));
    expect(user, matches(RegExp(r'\n[A-B]\) pass\n')));
  });

  test('draw prompt', () {
    var s = newGame(5);
    s = apply(s, const PassUpcard());
    s = apply(s, const PassUpcard());
    s = apply(s, const DrawStock());
    s = apply(s, legalActions(s).whereType<Discard>().first);
    expect(s.phase, Phase.draw);
    expect(_prompt(s).user, contains('Your turn: draw.\n'));
  });

  test('answer line per mode', () {
    final s = newGame(5);
    expect(
      _prompt(s, mode: AnswerMode.jsonAction).user,
      endsWith(
        '\n\nReply with JSON: '
        '{"action": "<the exact text of one legal move>"}',
      ),
    );
    expect(
      _prompt(s, mode: AnswerMode.jsonReason).user,
      endsWith(
        '\n\nReply with JSON: {"reason": "<one or two sentences>", '
        '"action": "<the exact text of one legal move>"}',
      ),
    );
    expect(
      _prompt(s, mode: AnswerMode.score).user,
      endsWith('\n\nAnswer with the letter of your move only.'),
    );
  });

  test('retry error appended', () {
    final s = newGame(5);
    final plain = _prompt(s).user;
    final retry = _prompt(s, retryError: 'no JSON object found').user;
    expect(
      retry,
      '$plain\n\nYour last answer was not accepted: '
      'no JSON object found. Answer again.',
    );
  });

  test('shuffle seed per decision', () {
    var s = newGame(5);
    s = apply(s, const PassUpcard());
    final v = viewFor(s, s.turn);
    expect(shuffleSeedFor(42, v), 42 * 100003 + 1 * 1009 + 1);
  });
}
