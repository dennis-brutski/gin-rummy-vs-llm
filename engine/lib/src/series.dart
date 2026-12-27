import 'actions.dart';
import 'game.dart';
import 'match.dart';
import 'player.dart';

/// One of the two sides of a series, whichever seat it has in a game.
enum Side { a, b }

/// One game of a schedule: its seed and who sits where.
final class SeriesGame {
  const SeriesGame(this.seed, {required this.seatOfA});

  final int seed;
  final int seatOfA;

  int seatOf(Side side) => side == Side.a ? seatOfA : 1 - seatOfA;
  Side sideAt(int seat) => seat == seatOfA ? Side.a : Side.b;
}

/// The alternating schedule: game `g` of [games] has seed `start + g`, with
/// side A in seat 0 on even `g`.
List<SeriesGame> alternatingGames(int start, int games) => [
  for (var g = 0; g < games; g++)
    SeriesGame(start + g, seatOfA: g.isEven ? 0 : 1),
];

/// The both-seats schedule: all [seeds] with side A in seat 0, then the same
/// seeds with side B in seat 0.
List<SeriesGame> bothSeatsGames(List<int> seeds) => [
  for (final seatOfA in [0, 1])
    for (final seed in seeds) SeriesGame(seed, seatOfA: seatOfA),
];

/// A finished game of a series, read by side.
final class SeriesRecord {
  const SeriesRecord(this.game, this.record) : _winCounts = true;

  const SeriesRecord._notCounted(this.game, this.record) : _winCounts = false;

  final SeriesGame game;
  final GameRecord record;
  final bool _winCounts;

  /// The side that won the game, counted or not; null without a winner.
  Side? get winner => switch (record.winner) {
    final int seat => game.sideAt(seat),
    null => null,
  };

  /// The side the game is a win for: [winner], or null if the win does not
  /// count.
  Side? get countedWinner => _winCounts ? winner : null;

  int pointsOf(Side side) => record.finalScores[game.seatOf(side)];

  /// This game as a win for nobody. Its points and hands still count.
  SeriesRecord withoutCountingWin() => SeriesRecord._notCounted(game, record);
}

/// Plays [game] between the players that [a] and [b] make for its seed.
///
/// [onDecision], if given, is `playGame`'s, told the side as well as the seat;
/// [onHandOver] is `playGame`'s.
Future<SeriesRecord> playSeriesGame(
  SeriesGame game, {
  required Player Function(int gameSeed) a,
  required Player Function(int gameSeed) b,
  void Function(
    Side side,
    GameState before,
    int seat,
    List<Action> legal,
    Decision d,
  )?
  onDecision,
  void Function(GameState over)? onHandOver,
}) async {
  final record = await playGame(
    [
      for (var seat = 0; seat < 2; seat++)
        (game.sideAt(seat) == Side.a ? a : b)(game.seed),
    ],
    game.seed,
    onDecision: onDecision == null
        ? null
        : (before, seat, legal, d) =>
              onDecision(game.sideAt(seat), before, seat, legal, d),
    onHandOver: onHandOver,
  );
  return SeriesRecord(game, record);
}
