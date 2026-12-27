import 'dart:async';
import 'dart:isolate';

import 'package:gin_engine/gin_engine.dart';

import 'levels.dart';

typedef _Question = ({
  Level level,
  int seed,
  PlayerView view,
  List<Action> legal,
});

/// An isolate that thinks for our bots, one move at a time, so that several
/// games can go on side by side.
final class LevelIsolate {
  LevelIsolate._(this._port, this._told, this._isolate, this._questions);

  /// Starts one that has the networks [files] has loaded by now.
  static Future<LevelIsolate> start(BotFiles files) async {
    final port = ReceivePort();
    final told = StreamIterator<Object?>(port);
    final isolate = await Isolate.spawn(
      _think,
      (files: files, answers: port.sendPort),
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    await told.moveNext();
    return LevelIsolate._(port, told, isolate, told.current! as SendPort);
  }

  final ReceivePort _port;
  final StreamIterator<Object?> _told;
  final Isolate _isolate;
  final SendPort _questions;

  /// The bot of [level] by the seed [seed], thinking here. It has no big gin
  /// to choose from if [Player.decide] does not offer it.
  Player player(Level level, {required int seed}) =>
      _RemoteLevel(this, level, seed);

  Future<Action> _ask(_Question question) async {
    _questions.send(question);
    if (!await _told.moveNext()) throw StateError('the isolate was stopped');
    return switch (_told.current) {
      final Action action => action,
      [final String error, final String? trace] => throw RemoteError(
        error,
        trace ?? '',
      ),
      _ => throw StateError('the isolate ended without an answer'),
    };
  }

  /// Ends it, whatever it does. Whoever waits for a move gets an error.
  void stop() {
    _port.close();
    _isolate.kill(priority: Isolate.immediate);
  }
}

final class _RemoteLevel implements Player {
  _RemoteLevel(this._isolate, this._level, this._seed);

  final LevelIsolate _isolate;
  final Level _level;
  final int _seed;

  @override
  String get name => _level.id;

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      Decision(
        await _isolate._ask((
          level: _level,
          seed: _seed,
          view: view,
          legal: legal,
        )),
      );
}

/// What the isolate does: it sends the port for questions, then the move for
/// each question.
Future<void> _think(({BotFiles files, SendPort answers}) job) async {
  final questions = ReceivePort();
  job.answers.send(questions.sendPort);
  await for (final question in questions) {
    final (:level, :seed, :view, :legal) = question as _Question;
    // A bot keeps nothing from one move to the next.
    final bot = levelPlayer(level, job.files, seed: seed);
    job.answers.send((await bot.decide(view, legal)).action);
  }
}
