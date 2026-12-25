import 'package:gin_engine/gin_engine.dart';

/// One step of a game: the deal of a hand ([action] null) or a move.
class ReplayStep {
  const ReplayStep({
    required this.state,
    this.before,
    this.action,
    this.decision,
  });

  /// The position after this step.
  final GameState state;

  /// The position the move was made in; null for a deal.
  final GameState? before;
  final Action? action;

  /// How [action] was chosen; null for a deal, or when it is not known.
  final Decision? decision;

  /// Who moved; null for a deal.
  int? get seat => before?.turn;
}

/// Every step of playing [ids] from [newGame]`(seed)`, dealing the next hand
/// whenever a hand is over and ids remain. Null if an id is not an action id
/// or not legal at its step ([isLegal]; the engine changed since the game was
/// saved).
///
/// [reasons] are the known reasons by hand number and turn (the moves made in
/// the hand before); a move listed there gets a [ReplayStep.decision], also
/// when its reason is null.
List<ReplayStep>? replaySteps(
  int seed,
  List<String> ids, {
  Map<(int, int), String?> reasons = const {},
}) {
  final steps = [ReplayStep(state: newGame(seed))];
  for (final id in ids) {
    if (steps.last.state.phase == Phase.handOver) {
      steps.add(ReplayStep(state: nextHand(steps.last.state)));
    }
    final before = steps.last.state;
    final Action action;
    try {
      action = actionFromId(id);
    } on FormatException {
      return null;
    }
    if (!isLegal(before, action)) return null;
    final move = (before.handNo, before.history.length);
    steps.add(
      ReplayStep(
        state: apply(before, action),
        before: before,
        action: action,
        decision: reasons.containsKey(move)
            ? Decision(action, reason: reasons[move])
            : null,
      ),
    );
  }
  return steps;
}

/// The position after [replaySteps]; null if an id is not legal at its step.
GameState? replayActions(int seed, List<String> ids) =>
    replaySteps(seed, ids)?.last.state;

/// One hand of a game: its deal and the moves made in it.
class ReplayHand {
  ReplayHand._(this.start, this.steps);

  /// The index of the hand's deal in the steps of the game.
  final int start;

  /// The hand's steps, the deal first.
  final List<ReplayStep> steps;

  /// The index of the hand's last step in the steps of the game.
  int get end => start + steps.length - 1;

  /// The position after the hand's last step.
  GameState get last => steps.last.state;

  int get number => last.handNo;

  /// How the hand ended; null when the game stopped in the middle of it.
  HandResult? get result => last.isHandOver ? last.lastHand : null;

  bool get endsGame => last.phase == Phase.gameOver;

  /// The hand's turns, in order.
  List<ReplayTurn> get turns {
    final turns = <List<ReplayStep>>[];
    for (final step in steps.skip(1)) {
      final last = turns.lastOrNull?.last;
      if (last != null && last.seat == step.seat && _isDraw(last.action)) {
        turns.last.add(step);
      } else {
        turns.add([step]);
      }
    }
    return [for (final t in turns) ReplayTurn._(t)];
  }

  /// The moves [seat] made in the hand, in order.
  List<ReplayStep> movesOf(int seat) => [
    for (final s in steps)
      if (s.seat == seat) s,
  ];
}

/// One turn of a hand: a pass, or a draw and the move that followed it, if
/// any yet.
class ReplayTurn {
  ReplayTurn._(this.steps);

  /// The turn's moves, one or two.
  final List<ReplayStep> steps;

  int get seat => steps.first.seat!;
}

bool _isDraw(Action? a) => switch (a) {
  DrawStock() || TakeDiscard() || TakeUpcard() => true,
  _ => false,
};

/// The hands of the game [steps], in order.
List<ReplayHand> replayHands(List<ReplayStep> steps) {
  final deals = [
    for (final (i, s) in steps.indexed)
      if (s.action == null) i,
  ];
  return [
    for (final (n, start) in deals.indexed)
      ReplayHand._(start, steps.sublist(start, deals.elementAtOrNull(n + 1))),
  ];
}

/// The hand dealt last in [steps], which has at least one deal.
ReplayHand currentHand(List<ReplayStep> steps) => replayHands(steps).last;

/// The card that [step] added to [seat]'s hand; null when it was no draw or
/// the other seat's.
Card? drawnCard(ReplayStep step, int seat) {
  if (step.seat != seat) return null;
  final held = step.before!.hands[seat].toSet();
  return step.state.hands[seat].where((c) => !held.contains(c)).firstOrNull;
}

/// The draw that began [seat]'s latest turn in [steps], which may be in an
/// earlier hand; null while that turn is only a draw or a pass, or before the
/// seat has moved.
Action? drawBeforeLastMove(List<ReplayStep> steps, int seat) {
  for (final hand in replayHands(steps).reversed) {
    final turn = hand.turns.where((t) => t.seat == seat).lastOrNull;
    if (turn != null) {
      return turn.steps.length > 1 ? turn.steps.first.action : null;
    }
  }
  return null;
}
