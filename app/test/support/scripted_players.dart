import 'dart:async';

import 'package:gin_engine/gin_engine.dart';

/// Plays the kinds of action in [plays]: at each decision, the first kind that
/// is legal, and of that kind the first legal action. By default it passes the
/// upcard, draws from the stock and discards its first legal card. Gives
/// [reason] with every move.
class ScriptedPlayer implements Player {
  ScriptedPlayer({
    this.plays = const [PassUpcard, DrawStock, Discard],
    this.reason,
  });

  /// Passes the upcard, but takes every discard it may; draws from the stock
  /// only when that is the only draw.
  ScriptedPlayer.takingDiscards()
    : this(plays: const [PassUpcard, TakeDiscard, DrawStock, Discard]);

  final List<Type> plays;
  final String? reason;

  @override
  String get name => 'scripted';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    for (final kind in plays) {
      for (final a in legal) {
        if (a.runtimeType == kind) return Decision(a, reason: reason);
      }
    }
    throw StateError('None of $plays is legal: $legal');
  }
}

/// Decides as [player] does, but holds each decision until [gate] completes;
/// without a gate it decides at once. Set a new [gate] to hold later
/// decisions. [calls] counts the decisions asked for.
class GatedPlayer implements Player {
  GatedPlayer(this.player, {this.gate});

  final Player player;
  Completer<void>? gate;
  int calls = 0;

  @override
  String get name => 'gated';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    calls++;
    final g = gate;
    if (g != null) await g.future;
    return player.decide(view, legal);
  }
}
