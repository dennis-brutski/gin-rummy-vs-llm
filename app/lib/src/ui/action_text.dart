import 'package:gin_engine/gin_engine.dart' as engine;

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

/// The draw that began [seat]'s latest turn in [history]; null while that turn
/// is only a draw or a pass, or before the seat has moved.
engine.Action? drawBeforeLastMove(
  List<({int seat, engine.Action action})> history,
  int seat,
) {
  final last = history.lastIndexWhere((h) => h.seat == seat);
  if (last < 1 || history[last - 1].seat != seat) return null;
  final before = history[last - 1].action;
  return switch (before) {
    engine.DrawStock() || engine.TakeDiscard() || engine.TakeUpcard() => before,
    _ => null,
  };
}
