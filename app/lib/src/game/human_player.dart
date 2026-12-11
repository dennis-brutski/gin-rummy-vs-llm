import 'dart:async';

import 'package:gin_engine/gin_engine.dart';

/// The person holding the phone. [decide] waits until the controller hands
/// in the tapped action through [submit] (see `GameController.act`).
class HumanPlayer implements Player {
  Completer<Decision>? _pending;

  @override
  String get name => 'You';

  /// Whether a [decide] call is waiting for [submit].
  bool get waiting => _pending != null;

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) {
    final pending = Completer<Decision>();
    _pending = pending;
    return pending.future;
  }

  /// Completes the waiting [decide] with [action]; ignored when none waits.
  void submit(Action action) {
    final pending = _pending;
    if (pending == null) return;
    _pending = null;
    pending.complete(Decision(action));
  }
}
