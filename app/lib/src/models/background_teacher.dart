import 'dart:async';
import 'dart:isolate';
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';

/// A [Player] that can be told to stop thinking.
abstract interface class StoppablePlayer implements Player {
  /// Gives up every decision being worked out: their futures never complete,
  /// neither with a decision nor with an error. Does nothing when there is
  /// none. The player can be asked again at once, without waiting for this
  /// future, which completes when the work has ended.
  Future<void> stop();
}

/// The engine's [TeacherPlayer], thinking in a background isolate so the
/// screen does not freeze while it plays out its deals.
///
/// Decides exactly as `TeacherPlayer(seed: seed, ...).decideNow` does, `meta`
/// included. Without [seed], each instance takes a random one.
final class BackgroundTeacher implements StoppablePlayer {
  BackgroundTeacher({int? seed, this.deals = 160, this.margin = 2})
    : seed = seed ?? Random().nextInt(1 << 31);

  final int seed;
  final int deals;
  final double margin;

  @override
  String get name => 'teacher';

  /// The questions being worked out.
  final _running = <_Question>{};

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    if (legal.length == 1) return Decision(legal.single);
    final question = _Question();
    _running.add(question);
    try {
      final d = await _inIsolate(
        TeacherPlayer(seed: seed, deals: deals, margin: margin),
        view,
        legal,
        question.isolatePort,
      );
      if (!question.stopped) return d;
    } catch (_) {
      // A killed isolate ends in an error, which nobody is to see.
      if (!question.stopped) rethrow;
    } finally {
      _running.remove(question);
      question.end();
    }
    return Completer<Decision>().future; // Stopped: never completes.
  }

  @override
  Future<void> stop() async {
    await Future.wait([for (final q in _running.toList()) q.stop()]);
  }

  /// [teacher]'s decision, worked out in an isolate that first sends itself to
  /// [isolatePort]. Static, so the isolate is sent nothing but its arguments.
  static Future<Decision> _inIsolate(
    TeacherPlayer teacher,
    PlayerView view,
    List<Action> legal,
    SendPort isolatePort,
  ) => Isolate.run(() {
    isolatePort.send(Isolate.current);
    return teacher.decideNow(view, legal);
  });
}

/// A decision being worked out in its own isolate, which [stop] kills.
class _Question {
  _Question() {
    _port.handler = (Object? isolate) {
      _isolate = isolate as Isolate;
      if (stopped) _kill();
    };
  }

  final _port = RawReceivePort();
  final _ended = Completer<void>();

  /// Null until the isolate has started.
  Isolate? _isolate;

  bool stopped = false;

  /// Where the isolate sends itself once it runs.
  SendPort get isolatePort => _port.sendPort;

  /// Kills the isolate, now or as soon as it has started; completes once it
  /// has ended.
  Future<void> stop() {
    stopped = true;
    _kill();
    return _ended.future;
  }

  void _kill() => _isolate?.kill(priority: Isolate.immediate);

  /// To be called when the isolate has ended.
  void end() {
    _port.close();
    _ended.complete();
  }
}

/// The Teacher behind the debug setting that shows the Teacher's values of
/// your moves: margin 2, a random seed and [deals] as chosen in the settings.
/// Never the Teacher you play against.
Player overlayTeacher(int deals) => BackgroundTeacher(deals: deals);
