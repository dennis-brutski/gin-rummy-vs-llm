import 'dart:async';

import 'package:gin_engine/gin_engine.dart';

/// The Thinking Neural bot, answering when the test says so. Like the real one
/// it answers null once it is stopped.
class FakeLookAhead {
  /// The searches asked for, oldest first.
  final asked = <({GameSeen seen, Completer<LookAhead?> answer})>[];

  /// How many of [asked] were stopped before their answer.
  int stopped = 0;

  Future<LookAhead?> call(
    PlayerView view,
    List<Action> legal, {
    required Future<void> stop,
  }) {
    final answer = Completer<LookAhead?>();
    asked.add((seen: (view: view, legal: legal), answer: answer));
    unawaited(
      stop.then((_) {
        if (answer.isCompleted) return;
        stopped++;
        answer.complete(null);
      }),
    );
    return answer.future;
  }

  /// Answers the last search.
  void answer(Action move, [Map<Action, double> winChances = const {}]) =>
      asked.last.answer.complete((move: move, winChances: winChances));
}

typedef GameSeen = ({PlayerView view, List<Action> legal});
