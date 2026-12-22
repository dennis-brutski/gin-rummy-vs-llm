import 'actions.dart';
import 'game.dart';
import 'player.dart';
import 'scoring.dart';
import 'view.dart';

/// The outcome of one whole game.
final class GameRecord {
  GameRecord({
    required this.seed,
    required List<String> players,
    required this.winner,
    required List<int> finalScores,
    required this.hands,
    required List<HandResult> handResults,
  }) : players = List.unmodifiable(players),
       finalScores = List.unmodifiable(finalScores),
       handResults = List.unmodifiable(handResults);

  final int seed;

  /// Names by seat.
  final List<String> players;

  /// Null only if the game hit `maxHands`.
  final int? winner;

  /// With bonuses at game over; plain scores if `maxHands` was hit.
  final List<int> finalScores;
  final int hands;
  final List<HandResult> handResults;
}

/// Plays a whole game between [players] (index = seat).
///
/// Throws a [StateError] if a player returns an action that is not legal.
/// [onDecision], if given, sees each legal decision with the position it was
/// made in, before it is applied.
Future<GameRecord> playGame(
  List<Player> players,
  int seed, {
  int maxHands = 200,
  void Function(GameState before, int seat, List<Action> legal, Decision d)?
  onDecision,
}) async {
  var s = newGame(seed);
  final results = <HandResult>[];
  while (true) {
    if (s.phase == Phase.handOver || s.phase == Phase.gameOver) {
      results.add(s.lastHand!);
      if (s.phase == Phase.gameOver || s.handNo >= maxHands) break;
      s = nextHand(s);
      continue;
    }
    final legal = legalActions(s);
    final player = players[s.turn];
    final d = await player.decide(viewFor(s, s.turn), legal);
    // isLegal also knows a knock with chosen melds, which the list leaves out.
    if (!legal.contains(d.action) && !isLegal(s, d.action)) {
      throw StateError(
        '${player.name} (seat ${s.turn}) played illegal "${d.action.id}"',
      );
    }
    onDecision?.call(s, s.turn, legal, d);
    s = apply(s, d.action);
  }
  final over = s.phase == Phase.gameOver;
  return GameRecord(
    seed: seed,
    players: [for (final p in players) p.name],
    winner: over ? s.lastHand!.winner : null,
    finalScores: s.finalScores ?? s.scores,
    hands: s.handNo,
    handResults: results,
  );
}
