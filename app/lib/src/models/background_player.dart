import 'dart:async';
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';

import 'search_isolate.dart';

/// Runs the engine's [NetSearchPlayer] in a [SearchIsolate], so that the
/// screen does not freeze while it thinks. Decides and looks ahead exactly as
/// that player does with the same [seed].
///
/// A decision's `meta` has the time from the call to the answer, as
/// `latency_ms: {'total': <milliseconds>}`. A single legal move is answered at
/// once and not timed.
///
/// Every move is made by a new player; the isolate and the weights stay.
final class BackgroundPlayer implements Player {
  /// Runs what [newPlayer] makes from the seed and the weights of [nets], in
  /// that order. They are loaded when there is first a choice to make.
  /// [newPlayer] goes to the isolate, so it may hold nothing of the app.
  /// Without [seed], each instance takes a random one; without [isolate] it
  /// thinks in the one that all bots share.
  BackgroundPlayer({
    required this.name,
    required this._newPlayer,
    required this._nets,
    int? seed,
    SearchIsolate? isolate,
  }) : seed = seed ?? Random().nextInt(1 << 31),
       _isolate = isolate ?? SearchIsolate.shared;

  @override
  final String name;
  final int seed;
  final NewSearchPlayer _newPlayer;
  final List<NetSource> _nets;
  final SearchIsolate _isolate;

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    final total = Stopwatch()..start();
    final move = (await _look(view, legal))!.move;
    if (legal.length == 1) return Decision(move);
    return Decision(
      move,
      meta: {
        'latency_ms': {'total': total.elapsedMilliseconds},
      },
    );
  }

  /// What [NetSearchPlayer.lookAhead] finds. Once [stop] completes, the work
  /// ends and the answer is null.
  Future<LookAhead?> lookAhead(
    PlayerView view,
    List<Action> legal, {
    required Future<void> stop,
  }) => _look(view, legal, stop);

  /// A single legal move is the answer at once.
  Future<LookAhead?> _look(
    PlayerView view,
    List<Action> legal, [
    Future<void>? stop,
  ]) async => legal.length == 1
      ? (move: legal.single, winChances: const <Action, double>{})
      : await _isolate.lookAhead(
          view,
          legal,
          nets: _nets,
          newPlayer: _newPlayer,
          seed: seed,
          stop: stop,
        );
}
