import 'dart:async';
import 'dart:isolate';
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';

/// Makes an engine player in the background isolate from its seed and the
/// weights it needs.
typedef NewEnginePlayer<P extends Player> = P Function(
  int seed,
  List<NetWeights> nets,
);

/// Runs an engine player in a background isolate, so that the screen does not
/// freeze while it thinks. Decides exactly as that player does with the same
/// [seed], `meta` included.
///
/// Every move is made by a new player in a new isolate.
final class BackgroundPlayer<P extends Player> implements Player {
  /// Runs what [newPlayer] makes from the seed and the weights that [nets]
  /// load, in that order. They are loaded when there is first a choice to make.
  /// [newPlayer] goes to the isolate, so it may hold nothing of the app.
  /// Without [seed], each instance takes a random one.
  BackgroundPlayer({
    required this.name,
    required this._newPlayer,
    this._nets = const [],
    int? seed,
  }) : seed = seed ?? Random().nextInt(1 << 31);

  @override
  final String name;
  final int seed;
  final NewEnginePlayer<P> _newPlayer;
  final List<Future<NetWeights> Function()> _nets;

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      (await _ask(view, legal, single: Decision.new, ask: _decide))!;

  static Future<Decision> _decide(
    Player player,
    PlayerView view,
    List<Action> legal,
  ) => player.decide(view, legal);

  /// The answer of [ask] in an isolate of its own, or that of [single], at
  /// once, for a single legal move. [ask] goes to the isolate too.
  ///
  /// Once [stop] completes, the isolate is killed and the answer is null.
  Future<A?> _ask<A extends Object>(
    PlayerView view,
    List<Action> legal, {
    required A Function(Action move) single,
    required Future<A> Function(P player, PlayerView view, List<Action> legal)
    ask,
    Future<void>? stop,
  }) async {
    if (legal.length == 1) return single(legal.single);
    var stopped = false;
    Isolate? isolate;
    unawaited(
      stop?.then((_) {
        stopped = true;
        isolate?.kill(priority: Isolate.immediate);
      }),
    );
    final nets = [for (final load in _nets) await load()];
    if (stopped) return null;
    final port = ReceivePort();
    try {
      isolate = await Isolate.spawn(
        _run,
        (
          answer: port.sendPort,
          work: _work(_newPlayer, seed, nets, ask, view, legal),
        ),
        onError: port.sendPort,
        onExit: port.sendPort,
      );
      if (stopped) isolate.kill(priority: Isolate.immediate);
      return switch (await port.first) {
        final A answer when !stopped => answer,
        [final Object error, final Object? trace] => throw RemoteError(
          '$error',
          '$trace',
        ),
        _ => null, // It was stopped: only its exit was told.
      };
    } finally {
      port.close();
    }
  }

  /// What the isolate does. Static, so that it gets a copy of these arguments
  /// and no more.
  static Future<Object> Function() _work<P extends Player, A extends Object>(
    NewEnginePlayer<P> newPlayer,
    int seed,
    List<NetWeights> nets,
    Future<A> Function(P player, PlayerView view, List<Action> legal) ask,
    PlayerView view,
    List<Action> legal,
  ) =>
      () => ask(newPlayer(seed, nets), view, legal);

  static Future<void> _run(
    ({SendPort answer, Future<Object> Function() work}) message,
  ) async => Isolate.exit(message.answer, await message.work());
}

/// What only the engine's [NetSearchPlayer] can be asked.
extension BackgroundLookAhead on BackgroundPlayer<NetSearchPlayer> {
  /// What [NetSearchPlayer.lookAhead] finds. Once [stop] completes, the work
  /// ends within a part of a round and the answer is null.
  Future<LookAhead?> lookAhead(
    PlayerView view,
    List<Action> legal, {
    required Future<void> stop,
  }) => _ask(
    view,
    legal,
    single: (move) => (move: move, winChances: const <Action, double>{}),
    ask: _lookAhead,
    stop: stop,
  );

  static Future<LookAhead> _lookAhead(
    NetSearchPlayer player,
    PlayerView view,
    List<Action> legal,
  ) => player.lookAhead(view, legal);
}
