import 'package:gin_engine/gin_engine.dart' as engine;

import '../game/game_store.dart';

/// A move in words: `Drew from the stock.`, `Discarded J♥.`
String describeAction(engine.Action a) => switch (a) {
  engine.DrawStock() => 'Drew from the stock.',
  engine.TakeDiscard(:final card) => 'Took $card from the discard.',
  engine.TakeUpcard(:final card) => 'Took the upcard $card from the discard.',
  engine.PassUpcard() => 'Passed.',
  engine.Discard(:final card) => 'Discarded $card.',
  engine.Knock(:final discard) => 'Knocked, discarding $discard.',
  engine.Gin(:final discard) => 'Went gin, discarding $discard.',
  engine.BigGin() => 'Big gin.',
};

/// The draw that began [seat]'s latest turn in [steps]; null while that turn
/// is only a draw or a pass, or before the seat has moved. A deal has no seat,
/// so this never reaches back into an earlier hand.
engine.Action? drawBeforeLastMove(List<ReplayStep> steps, int seat) {
  final last = steps.lastIndexWhere((s) => s.seat == seat);
  if (last < 1 || steps[last - 1].seat != seat) return null;
  final before = steps[last - 1].action;
  return switch (before) {
    engine.DrawStock() || engine.TakeDiscard() || engine.TakeUpcard() => before,
    _ => null,
  };
}
