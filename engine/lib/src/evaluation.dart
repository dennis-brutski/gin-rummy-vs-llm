import 'scoring.dart';
import 'series.dart';
import 'stats.dart';

/// How one side did against the other over the games of a series.
final class SideResult {
  /// Counts [side]'s results in [games], in any order. [player] is only the
  /// name to report it by: both sides may have the same.
  SideResult(this.player, Side side, Iterable<SeriesRecord> games) {
    for (final game in games) {
      final seat = game.game.seatOf(side);
      this.games++;
      if (game.countedWinner == side) wins++;
      points += game.pointsOf(side);
      for (final hand in game.record.handResults) {
        hands++;
        if (hand.kind == EndKind.draw) drawnHands++;
        if (hand.winner != seat) continue;
        handWins++;
        if (hand.kind == EndKind.gin || hand.kind == EndKind.bigGin) ginHands++;
        if (hand.undercut) undercutHands++;
      }
    }
  }

  final String player;

  /// Games played, those without a winner included.
  int games = 0;

  /// Games won, those whose win does not count left out.
  int wins = 0;

  /// Over all games, with the bonuses at game over.
  int points = 0;

  /// Hands played, won by either side or drawn.
  int hands = 0;

  /// Hands this player won, by any end.
  int handWins = 0;

  /// Hands nobody won: the hand was a draw.
  int drawnHands = 0;

  /// [handWins] as a share of the hands someone won.
  double get handWinRate => _share(handWins, hands - drawnHands);

  /// The 95% Wilson interval of [handWinRate]. Hands in the same game are not
  /// independent, so this interval is a little too narrow.
  ({double lo, double hi}) get handInterval =>
      wilson(handWins, hands - drawnHands);

  /// Hands this player won by gin or big gin.
  int ginHands = 0;

  /// Hands this player won by undercutting.
  int undercutHands = 0;

  double get winRate => _share(wins, games);

  /// The 95% Wilson interval of [winRate].
  ({double lo, double hi}) get interval => wilson(wins, games);

  double get averagePoints => _share(points, games);

  /// [ginHands] as a share of all [hands] played.
  double get ginShare => _share(ginHands, hands);

  /// [undercutHands] as a share of all [hands] played.
  double get undercutShare => _share(undercutHands, hands);

  /// Whether this player wins more than half the games, beyond chance.
  bool get beats => interval.lo > 0.5;

  static double _share(int part, int whole) => whole == 0 ? 0 : part / whole;
}

/// Both sides of a pair of players.
typedef PairResult = ({SideResult a, SideResult b});

/// The result of every pair, and how many opponents each player beats.
typedef Evaluation = ({
  List<PairResult> pairs,
  Map<String, int> opponentsBeaten,
});

/// Every pair of [players], in the order listed.
List<(String, String)> pairsOf(List<String> players) => [
  for (var i = 0; i < players.length; i++)
    for (var j = i + 1; j < players.length; j++) (players[i], players[j]),
];

/// Counts the games of every pair of [players]: `games[i]` holds those of
/// `pairsOf(players)[i]`, in any order, the pair's first player as side A.
/// Names must differ, for the count of opponents beaten.
Evaluation evaluate(List<String> players, List<List<SeriesRecord>> games) {
  final pairs = <PairResult>[];
  final beaten = {for (final p in players) p: 0};
  for (final (i, (a, b)) in pairsOf(players).indexed) {
    final pair = (
      a: SideResult(a, Side.a, games[i]),
      b: SideResult(b, Side.b, games[i]),
    );
    pairs.add(pair);
    for (final side in [pair.a, pair.b]) {
      if (side.beats) beaten[side.player] = beaten[side.player]! + 1;
    }
  }
  return (pairs: pairs, opponentsBeaten: beaten);
}
