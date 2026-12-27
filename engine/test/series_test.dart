import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

/// A [GreedyPlayer] under a [name] of the test's choice.
final class _Named implements Player {
  _Named(this.name);

  final _greedy = GreedyPlayer();

  @override
  final String name;

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) =>
      _greedy.decide(view, legal);
}

HandResult _hand(EndKind kind, int winner, {bool undercut = false}) =>
    HandResult(
      kind: kind,
      winner: winner,
      points: 10,
      undercut: undercut,
      knocker: undercut ? 1 - winner : winner,
      knockerMelds: null,
      defenderMelds: null,
      laidOff: const [],
    );

/// A game in which both players have the same name.
SeriesRecord _record(
  SeriesGame game,
  int? winner,
  List<int> scores, [
  List<HandResult> hands = const [],
]) => SeriesRecord(
  game,
  GameRecord(
    seed: game.seed,
    players: const ['same', 'same'],
    winner: winner,
    finalScores: scores,
    hands: hands.length,
    handResults: hands,
  ),
);

void main() {
  const aFirst = SeriesGame(1, seatOfA: 0);
  const bFirst = SeriesGame(2, seatOfA: 1);

  group('schedules', () {
    List<(int, int)> seedsAndSeats(List<SeriesGame> games) => [
      for (final g in games) (g.seed, g.seatOfA),
    ];

    test('alternating: A in seat 0 on even games', () {
      expect(seedsAndSeats(alternatingGames(7, 4)), [
        (7, 0),
        (8, 1),
        (9, 0),
        (10, 1),
      ]);
    });

    test('both seats: all seeds with A in seat 0, then with B there', () {
      expect(seedsAndSeats(bothSeatsGames([7, 3])), [
        (7, 0),
        (3, 0),
        (7, 1),
        (3, 1),
      ]);
    });

    test('a game knows the side of each seat', () {
      expect([aFirst.sideAt(0), aFirst.sideAt(1)], [Side.a, Side.b]);
      expect([bFirst.sideAt(0), bFirst.sideAt(1)], [Side.b, Side.a]);
      expect([bFirst.seatOf(Side.a), bFirst.seatOf(Side.b)], [1, 0]);
    });
  });

  group('playSeriesGame', () {
    for (final game in [aFirst, bFirst]) {
      test('A in seat ${game.seatOfA}: players, seed and decisions', () async {
        final seeds = <int>[];
        final decisions = <(Side, int)>{};
        final played = await playSeriesGame(
          game,
          a: (seed) {
            seeds.add(seed);
            return _Named('a');
          },
          b: (seed) {
            seeds.add(seed);
            return _Named('b');
          },
          onDecision: (side, before, seat, legal, d) {
            expect(before.turn, seat);
            expect(legal, contains(d.action));
            decisions.add((side, seat));
          },
        );

        expect(seeds, [game.seed, game.seed]);
        final names = game.seatOfA == 0 ? ['a', 'b'] : ['b', 'a'];
        expect(played.record.players, names);
        expect(decisions, {(Side.a, game.seatOfA), (Side.b, 1 - game.seatOfA)});
        final direct = await playGame([
          for (final n in names) _Named(n),
        ], game.seed);
        expect(played.record.seed, game.seed);
        expect(played.record.finalScores, direct.finalScores);
        expect(played.record.winner, direct.winner);
      });
    }
  });

  group('results by side', () {
    test('go to the right side in both seats, whatever the names', () {
      final records = [
        _record(
          aFirst,
          0,
          [100, 20],
          [
            _hand(EndKind.gin, 0),
            HandResult.drawn,
            _hand(EndKind.knock, 1, undercut: true),
          ],
        ),
        _record(
          bFirst,
          1,
          [30, 200],
          [_hand(EndKind.bigGin, 1), _hand(EndKind.knock, 0)],
        ),
        _record(bFirst, 0, [300, 5], [_hand(EndKind.gin, 0)]),
        _record(aFirst, null, [1, 2]),
      ];
      expect(
        [for (final r in records) r.winner],
        [Side.a, Side.a, Side.b, null],
      );
      expect(records[1].pointsOf(Side.a), 200);
      expect(records[1].pointsOf(Side.b), 30);

      final a = SideResult('same', Side.a, records);
      final b = SideResult('same', Side.b, records);
      expect([a.games, a.wins, a.points], [4, 2, 306]);
      expect([b.games, b.wins, b.points], [4, 1, 352]);
      expect([a.hands, a.handWins, a.drawnHands], [6, 2, 1]);
      expect([b.hands, b.handWins, b.drawnHands], [6, 3, 1]);
      expect([a.ginHands, a.undercutHands], [2, 0]);
      expect([b.ginHands, b.undercutHands], [1, 1]);
      expect(a.interval, wilson(2, 4));
      expect(a.handInterval, wilson(2, 5));
    });

    test('a win marked as not counted is a win for nobody', () {
      final won = _record(
        bFirst,
        1,
        [30, 200],
        [_hand(EndKind.gin, 1)],
      ).withoutCountingWin();
      expect(won.winner, Side.a);
      expect(won.countedWinner, isNull);

      final a = SideResult('a', Side.a, [won]);
      final b = SideResult('b', Side.b, [won]);
      expect([a.games, a.wins, a.points], [1, 0, 200]);
      expect([b.games, b.wins, b.points], [1, 0, 30]);
      expect([a.handWins, a.ginHands], [1, 1]);
    });
  });

  test('onHandOver sees the end of every hand, also the last', () async {
    final overs = <GameState>[];
    final SeriesRecord(:record) = await playSeriesGame(
      aFirst,
      a: (_) => _Named('a'),
      b: (_) => _Named('b'),
      onHandOver: overs.add,
    );
    expect(overs.map((s) => s.lastHand), record.handResults);
    expect(
      [for (final s in overs) s.handNo],
      [for (var n = 1; n <= record.hands; n++) n],
    );
    expect(overs.map((s) => s.isHandOver), everyElement(isTrue));
    expect(overs.last.phase, Phase.gameOver);
  });
}
