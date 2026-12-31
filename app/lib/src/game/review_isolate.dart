import 'dart:async';
import 'dart:isolate';

import 'package:gin_engine/gin_engine.dart';

import '../models/search_isolate.dart';
import 'hand_reviewer.dart';

/// What the isolate starts with. The networks are files as [NetSource] gives
/// them.
typedef _Start = ({
  Isolate parent,
  SendPort answers,
  TransferableTypedData net,
  (int inputs, int outputs) netSize,
  TransferableTypedData dealing,
  (int inputs, int outputs) dealingSize,
  int cores,
});

/// A [ReviewRun] in an isolate that reads the networks and shares the tasks
/// out to isolates of its own. It starts with the first tasks.
final class ReviewIsolate implements ReviewRun {
  /// [net] plays the hands and [dealing] deals them, on [cores] cores.
  ReviewIsolate({
    required this._net,
    required this._dealing,
    required this._cores,
  }) {
    // Nobody may be asking when it ends.
    _end.future.ignore();
  }

  final NetSource _net;
  final NetSource _dealing;
  final int _cores;

  /// Completes with null when it is closed, and fails when the isolate does.
  final _end = Completer<List<ReviewAnswer>?>();
  late final Future<SendPort> _tasks = _start();
  final _started = Completer<SendPort>();
  ReceivePort? _told;
  Isolate? _isolate;
  Completer<List<ReviewAnswer>?>? _asked;

  @override
  Future<List<ReviewAnswer>?> answers(List<ReviewTask> tasks) =>
      _end.isCompleted
      ? _end.future
      : Future.any([_end.future, _ask(tasks)]);

  Future<List<ReviewAnswer>?> _ask(List<ReviewTask> tasks) async {
    final port = await _tasks;
    final asked = _asked = Completer();
    port.send(tasks);
    return asked.future;
  }

  Future<SendPort> _start() async {
    final [net, dealing] = await Future.wait([_net.bytes(), _dealing.bytes()]);
    if (_end.isCompleted) return _started.future;
    final told = _told = ReceivePort()..listen(_hear);
    final isolate = await Isolate.spawn(
      _review,
      (
        parent: Isolate.current,
        answers: told.sendPort,
        net: TransferableTypedData.fromList([net]),
        netSize: (_net.inputs, _net.outputs),
        dealing: TransferableTypedData.fromList([dealing]),
        dealingSize: (_dealing.inputs, _dealing.outputs),
        cores: _cores,
      ),
      onError: told.sendPort,
      onExit: told.sendPort,
      debugName: 'review',
    );
    _isolate = isolate;
    if (_end.isCompleted) isolate.kill(priority: Isolate.immediate);
    return _started.future;
  }

  void _hear(Object? told) {
    switch (told) {
      case final SendPort tasks:
        _started.complete(tasks);
      case (final List<ReviewAnswer> answers,):
        _asked?.complete(answers);
      case [final Object error, final Object? trace]:
        _fail(RemoteError('$error', '$trace'));
      default:
        _fail(StateError('the reviewing isolate ended'));
    }
  }

  void _fail(Object error) {
    _told?.close();
    if (!_end.isCompleted) _end.completeError(error);
  }

  @override
  Future<void> close() async {
    if (!_end.isCompleted) _end.complete(null);
    _told?.close();
    // The isolates it started end with it.
    _isolate?.kill(priority: Isolate.immediate);
  }
}

/// What the isolate does. It ends with its parent, and with the first error.
Future<void> _review(_Start start) async {
  endWith(start.parent);
  NetWeights read(TransferableTypedData bytes, (int, int) size) =>
      NetWeights.fromBytes(
        bytes.materialize().asUint8List(),
        inputs: size.$1,
        outputs: size.$2,
      );
  final playouts = ReviewPlayouts(
    net: read(start.net, start.netSize),
    dealing: read(start.dealing, start.dealingSize),
  );
  final workers = Workers(start.cores, playouts.answer);
  final tasks = ReceivePort();
  start.answers.send(tasks.sendPort);
  await for (final asked in tasks) {
    start.answers.send((await workers.answers(asked as List<ReviewTask>),));
  }
}
