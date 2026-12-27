// The JSON messages between gin-bot and another bot (bin/src/gin_bot/).
import 'dart:convert';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

import '../bin/src/gin_bot/messages.dart';

/// Every position of the games of [seeds] between two Greedys, with the legal
/// moves, and the end of every hand.
Future<({List<(GameState, List<Action>)> moves, List<GameState> overs})> _games(
  Iterable<int> seeds,
) async {
  final moves = <(GameState, List<Action>)>[];
  final overs = <GameState>[];
  for (final seed in seeds) {
    await playGame(
      [GreedyPlayer(), GreedyPlayer()],
      seed,
      onDecision: (before, _, legal, _) => moves.add((before, legal)),
      onHandOver: overs.add,
    );
  }
  return (moves: moves, overs: overs);
}

/// [message] as the other side reads it.
Map<String, Object?> _sent(Map<String, Object?> message) =>
    jsonDecode(jsonEncode(message)) as Map<String, Object?>;

List<String> _texts(Iterable<Object> all) => [for (final x in all) '$x'];

/// All cards in [json], wherever they are.
Set<Card> _cardsIn(Object? json) => {
  for (final match in RegExp(
    '(10|[A2-9JQK])[♣♦♥♠]',
  ).allMatches(jsonEncode(json)))
    Card.parse(match[0]!),
};

void main() {
  test('a move message has the fields of the format', () {
    final s = apply(newGame(1), const PassUpcard());
    final view = viewFor(s, 1);
    final upcard = view.discardPile.single;
    expect(_sent(moveMessage(view, legalActions(s))), {
      'type': 'move',
      'handNo': 1,
      'seat': 1,
      'phase': 'upcard',
      'hand': _texts(view.hand),
      'discardPile': ['$upcard'],
      'stockCount': 31,
      'scores': [0, 0],
      'takenThisTurn': null,
      'history': [
        [0, 'pass'],
      ],
      'legal': ['take upcard $upcard', 'pass'],
    });
  });

  test('a position goes there and back unchanged in every phase', () async {
    final phases = <Phase>{};
    var taken = 0;
    for (final (s, legal) in (await _games([1, 2])).moves) {
      final view = viewFor(s, s.turn);
      final read = readMoveMessage(_sent(moveMessage(view, legal)));
      expect(read.legal, legal);
      expect(read.view.seat, view.seat);
      expect(read.view.hand, view.hand);
      expect(read.view.discardPile, view.discardPile);
      expect(read.view.stockCount, view.stockCount);
      expect(read.view.history, view.history);
      expect(read.view.scores, view.scores);
      expect(read.view.phase, view.phase);
      expect(read.view.handNo, view.handNo);
      expect(read.view.takenThisTurn, view.takenThisTurn);
      phases.add(view.phase);
      if (view.takenThisTurn != null) taken++;
    }
    expect(phases, {Phase.upcard, Phase.draw, Phase.discard});
    expect(taken, greaterThan(0));
  });

  test('a move message has no seed and no hidden card', () async {
    for (final (s, legal) in (await _games([3, 4])).moves) {
      final message = _sent(moveMessage(viewFor(s, s.turn), legal));
      expect(message.keys, isNot(contains('seed')));
      final hidden = {...s.hands[1 - s.turn], ...s.stock};
      final shown = _cardsIn(message['history']);
      expect(_cardsIn(message).intersection(hidden).difference(shown), isEmpty);
    }
  });

  group('a handOver message', () {
    test('has the hands, the points and how it ended', () async {
      final kinds = <Object?>{};
      var laidOff = 0;
      for (final s in (await _games([for (var n = 1; n <= 40; n++) n])).overs) {
        final result = s.lastHand!;
        if (result.kind == EndKind.draw) continue;
        final m = _sent(handOverMessage(s));
        expect(m.keys, [
          ...['type', 'handNo', 'kind', 'winner', 'points', 'undercut'],
          ...['knocker', 'knockerMelds', 'knockerDeadwood', 'defenderMelds'],
          ...['defenderDeadwood', 'laidOff', 'scores'],
        ]);
        expect(m['type'], 'handOver');
        expect(m['handNo'], s.handNo);
        expect(m['kind'], result.kind.name);
        expect(m['winner'], result.winner);
        expect(m['points'], result.points);
        expect(m['undercut'], result.undercut);
        expect(m['knocker'], result.knocker);
        expect(m['scores'], s.scores);
        expect(_cardsIn([m['knockerMelds'], m['knockerDeadwood']]), {
          ...s.hands[result.knocker!],
        });
        expect(
          _cardsIn([m['defenderMelds'], m['defenderDeadwood'], m['laidOff']]),
          {...s.hands[1 - result.knocker!]},
        );
        for (final meld in m['knockerMelds']! as List) {
          expect(isMeld([..._cardsIn(meld)]), isTrue);
        }
        kinds.add(m['kind']);
        laidOff += (m['laidOff']! as List).length;
      }
      expect(kinds, containsAll(['knock', 'gin']));
      expect(laidOff, greaterThan(0));
    });

    test('shows no hand after a draw', () {
      final s = newGame(1);
      final over = GameState.debug(
        seed: s.seed,
        handNo: 4,
        dealer: 0,
        turn: 1,
        phase: Phase.handOver,
        hands: s.hands,
        stock: s.stock,
        discardPile: s.discardPile,
        scores: const [12, 30],
        handsWon: const [1, 2],
        history: const [],
        takenThisTurn: null,
        lastHand: HandResult.drawn,
        finalScores: null,
      );
      expect(_sent(handOverMessage(over)), {
        'type': 'handOver',
        'handNo': 4,
        'kind': 'draw',
        'winner': null,
        'points': 0,
        'undercut': false,
        'knocker': null,
        'knockerMelds': <Object?>[],
        'knockerDeadwood': <Object?>[],
        'defenderMelds': <Object?>[],
        'defenderDeadwood': <Object?>[],
        'laidOff': <Object?>[],
        'scores': [12, 30],
      });
    });
  });

  group('readMoveMessage refuses', () {
    final s = newGame(1);
    final good = _sent(moveMessage(viewFor(s, 0), legalActions(s)));
    for (final (name, change) in <(String, Map<String, Object?>)>[
      ('another type', {'type': 'handOver'}),
      ('a seat that is not there', {'seat': 2}),
      ('an unknown phase', {'phase': 'lunch'}),
      ('a phase without a move', {'phase': 'handOver'}),
      (
        'a hand that is not cards',
        {
          'hand': ['1♠'],
        },
      ),
      ('a hand of the wrong type', {'hand': 7}),
      (
        'one score',
        {
          'scores': [0],
        },
      ),
      ('no legal move', {'legal': <String>[]}),
      (
        'an unknown move',
        {
          'legal': ['fold'],
        },
      ),
      (
        'a history entry without a move',
        {
          'history': [
            [1],
          ],
        },
      ),
    ]) {
      test(name, () {
        expect(
          () => readMoveMessage({...good, ...change}),
          throwsFormatException,
        );
      });
    }

    test('a missing field, naming it', () {
      for (final key in good.keys) {
        expect(
          () => readMoveMessage({...good}..remove(key)),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('"$key"'),
            ),
          ),
        );
      }
    });
  });
}
