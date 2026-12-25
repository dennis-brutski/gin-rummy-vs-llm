import 'dart:async';
import 'dart:isolate';

import 'package:gin_engine/src/workers.dart';
import 'package:test/test.dart';

/// What the workers of these tests do: ask themselves how often they were asked
/// before, which only a worker that stays can know.
var _asked = 0;
(int, int) _squareAndAsked(int n) => (n * n, ++_asked);

int _failsAt3(int n) => n == 3 ? throw StateError('no 3') : n;

/// Fails with an error that can't leave its isolate.
int _failsUnsendably(int n) => throw _Unsendable();

class _Unsendable implements Exception {
  final port = ReceivePort();

  @override
  String toString() => 'has a port';
}

int _endsAt3(int n) => n == 3 ? Isolate.exit() : n;

/// Tells [port] of the worker's work and end, and then works without an end.
int Function(int) _endless(SendPort port) => (n) {
  Isolate.current.addOnExitListener(port, response: 'gone');
  port.send('works');
  while (true) {}
};

void main() {
  const soon = Duration(seconds: 20);

  test('give the answers in the order of the questions', () async {
    final workers = Workers(3, _squareAndAsked);
    addTearDown(workers.stop);
    final answers = await workers.answers([for (var n = 0; n < 20; n++) n]);
    expect(
      [for (final (square, _) in answers) square],
      [for (var n = 0; n < 20; n++) n * n],
    );
    expect(await workers.answers([]), isEmpty);
  });

  test('stay the same ones from one call to the next', () async {
    final workers = Workers(1, _squareAndAsked);
    addTearDown(workers.stop);
    await workers.answers([1, 2]);
    expect(await workers.answers([5]), [(25, 3)]);
  });

  test('an error in one reaches the caller', () async {
    final workers = Workers(2, _failsAt3);
    addTearDown(workers.stop);
    await expectLater(
      workers.answers([1, 2, 3, 4]).timeout(soon),
      throwsA(isA<StateError>().having((e) => e.message, 'text', 'no 3')),
    );
  });

  test('an error that cannot be sent reaches the caller as text', () async {
    final workers = Workers(2, _failsUnsendably);
    addTearDown(workers.stop);
    await expectLater(
      workers.answers([1]).timeout(soon),
      throwsA(
        isA<RemoteError>().having((e) => '$e', 'text', contains('has a port')),
      ),
    );
  });

  test('one that ends without an answer is an error too', () async {
    final workers = Workers(2, _endsAt3);
    addTearDown(workers.stop);
    await expectLater(
      workers.answers([1, 2, 3, 4]).timeout(soon),
      throwsStateError,
    );
  });

  test('end when stopped, even while they work', () async {
    final port = ReceivePort();
    final told = StreamIterator(port.timeout(soon));
    addTearDown(port.close);
    final workers = Workers(2, _endless(port.sendPort));
    unawaited(workers.answers([1, 2]).then((_) {}, onError: (_) {}));
    for (final what in ['works', 'works']) {
      await told.moveNext();
      expect(told.current, what);
    }
    await workers.stop();
    for (final what in ['gone', 'gone']) {
      await told.moveNext();
      expect(told.current, what);
    }
  });

  group('a worker ends by itself', () {
    /// Starts a worker of [parent] and gives what it tells: the port for its
    /// questions, and null when it ends.
    Future<StreamIterator<Object?>> start(Isolate parent) async {
      final port = ReceivePort();
      addTearDown(port.close);
      await Isolate.spawn(workFor<int, int>, (
        parent: parent,
        answers: port.sendPort,
        work: _failsAt3,
      ), onExit: port.sendPort);
      return StreamIterator(port.timeout(soon));
    }

    test('when the isolate that started it is killed', () async {
      final parent = await Isolate.spawn(_waits, null);
      final told = await start(parent);
      await told.moveNext();
      final questions = told.current as SendPort;
      // It waits for questions for as long as its parent lives, longer than it
      // takes to give up on one that is gone.
      await Future<void>.delayed(const Duration(seconds: 7));
      questions.send(1);
      await told.moveNext();
      expect(told.current, (1,));
      parent.kill(priority: Isolate.immediate);
      await told.moveNext();
      expect(told.current, isNull);
    });

    test('when that isolate was gone before the worker started', () async {
      final exit = ReceivePort();
      final parent = await Isolate.spawn(_waits, null, onExit: exit.sendPort);
      parent.kill(priority: Isolate.immediate);
      await exit.first;
      final told = await start(parent);
      await told.moveNext();
      expect(told.current, isA<SendPort>());
      await told.moveNext();
      expect(told.current, isNull);
    });
  });
}

/// An isolate that does nothing until it is killed.
void _waits(Object? _) => ReceivePort();
