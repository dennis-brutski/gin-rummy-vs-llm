import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

import '../decision_log.dart';
import '../move_stats.dart';

/// A finished game and the outcomes of each side's decisions. A bot's count as
/// neither illegal nor a fallback.
typedef ModelGame = ({
  SeriesRecord played,
  Map<Side, List<DecisionOutcome>> outcomes,
});

/// Plays [game] as [playSeriesGame] does and writes its decision log to [log]
/// under [gameId]. A game its winner needed a fallback for is a win for nobody
/// ([countsAsWin]). [models] are the sides a model plays.
Future<ModelGame> playModelGame(
  SeriesGame game, {
  required Player Function(int gameSeed) a,
  required Player Function(int gameSeed) b,
  required Set<Side> models,
  required IOSink log,
  required String gameId,
  required String device,
}) async {
  final decisions = DecisionLog(
    write: log.writeln,
    now: DateTime.now,
    gameId: gameId,
    device: device,
  );
  final outcomes = {for (final side in Side.values) side: <DecisionOutcome>[]};
  final played = await playSeriesGame(
    game,
    a: a,
    b: b,
    onDecision: (side, before, seat, legal, d) {
      decisions.onDecision(before, seat, legal, d);
      outcomes[side]!.add(DecisionOutcome.of(d));
    },
  );
  decisions.onGameEnd(played.record, [
    for (var seat = 0; seat < 2; seat++)
      models.contains(game.sideAt(seat)) ? 'local_llm' : 'bot',
  ]);
  await log.flush();
  final winner = played.winner;
  final counts =
      winner == null ||
      countsAsWin(played.record, game.seatOf(winner), outcomes[winner]!);
  return (
    played: counts ? played : played.withoutCountingWin(),
    outcomes: outcomes,
  );
}
