import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:test/test.dart';

/// Seat 0 has taken the upcard and must discard from 11 cards.
GameState _discardPhase(int seed) {
  final s = newGame(seed);
  return apply(s, legalActions(s).whereType<TakeUpcard>().single);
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

void main() {
  test('system is the primer', () {
    expect(_prompt(newGame(5)).system, rulesPrimer);
    expect(rulesPrimer, startsWith('You are playing gin rummy'));
    expect(promptVersion, 'v1');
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
        'Top of the discard pile: $upcard (1 card in the pile). '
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
      for (final s in [newGame(seed), _discardPhase(seed)]) {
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
