import 'dart:async';
import 'dart:isolate';

/// Isolates that answer questions of type [Q] with `work`, all the same way.
/// Each gets a copy of `work`, with all it holds, once, and keeps it until
/// [stop].
///
/// They also end when the isolate that started them does, even if it is killed.
final class Workers<Q, A> {
  Workers(int count, A Function(Q question) work)
    : _all = [for (var i = 0; i < count; i++) _Worker(work)];

  final List<_Worker<Q, A>> _all;

  /// The answer to each of [questions]. Each question goes to whichever worker
  /// is free. Fails with the first error in a worker; after that, only [stop]
  /// may be called.
  Future<List<A>> answers(List<Q> questions) async {
    final answers = List<A?>.filled(questions.length, null);
    var next = 0;
    Future<void> keepAsking(_Worker<Q, A> worker) async {
      await worker.ready;
      while (next < questions.length) {
        final n = next++;
        answers[n] = await worker.ask(questions[n]);
      }
    }

    await Future.wait(_all.map(keepAsking), eagerError: true);
    return [for (final answer in answers) answer as A];
  }

  /// Ends the workers, whatever they do.
  Future<void> stop() => Future.wait([for (final w in _all) w.stop()]);
}

/// One worker, as the isolate that started it sees it.
final class _Worker<Q, A> {
  _Worker(A Function(Q) work) {
    _isolate = Isolate.spawn(
      workFor<Q, A>,
      (parent: Isolate.current, answers: _port.sendPort, work: work),
      onError: _port.sendPort,
      onExit: _port.sendPort,
    );
    // Not awaited by anyone yet: whoever asks will see the error.
    ready = _start()..ignore();
  }

  final _port = ReceivePort();
  late final _told = StreamIterator<Object?>(_port);
  late final Future<Isolate> _isolate;
  late final SendPort _questions;

  /// Completes when the worker has started.
  late final Future<void> ready;

  Future<void> _start() async {
    await _isolate;
    _questions = await _next() as SendPort;
  }

  Future<A> ask(Q question) async {
    _questions.send(question);
    final (answer,) = await _next() as (A,);
    return answer;
  }

  /// What the worker tells next. Throws if that is an error or its end.
  Future<Object?> _next() async {
    if (!await _told.moveNext()) throw StateError('the worker was stopped');
    return switch (_told.current) {
      (:final Object error, :final StackTrace trace) =>
        Error.throwWithStackTrace(error, trace),
      [final String error, final String? trace] => throw RemoteError(
        error,
        trace ?? '',
      ),
      null => throw StateError('the worker ended without an answer'),
      final told => told,
    };
  }

  Future<void> stop() async {
    _port.close();
    final Isolate isolate;
    try {
      isolate = await _isolate;
    } catch (_) {
      return; // It never started, which [ready] has told.
    }
    isolate.kill(priority: Isolate.immediate);
  }
}

/// What a worker of [parent] does: it sends to `answers` the port it takes
/// questions from, then each answer as a record of one. An error ends it.
void workFor<Q, A>(
  ({Isolate parent, SendPort answers, A Function(Q question) work}) job,
) {
  final (:parent, :answers, :work) = job;
  endWith(parent);
  final questions = ReceivePort();
  answers.send(questions.sendPort);
  questions.listen((question) {
    try {
      answers.send((work(question as Q),));
    } catch (error, trace) {
      try {
        Isolate.exit(answers, (error: error, trace: trace));
      } on ArgumentError {
        // It can't be sent. Uncaught, its text is.
        Error.throwWithStackTrace(error, trace);
      }
    }
  });
}

/// Ends this isolate once [parent], which started it, is gone, however it went.
void endWith(Isolate parent) {
  final gone = ReceivePort()..listen((_) => Isolate.exit());
  parent.addOnExitListener(gone.sendPort);

  // An isolate that is already gone tells nobody, so [parent] must answer once
  // after it was asked to tell. It does even while it calculates. Several
  // seconds are counted instead of one long wait: when the system has frozen
  // the app, a single timer could end before the answer is read.
  var seconds = 0;
  final timer = Timer.periodic(const Duration(seconds: 1), (_) {
    if (++seconds == 5) Isolate.exit();
  });
  final here = ReceivePort();
  here.listen((_) {
    timer.cancel();
    here.close();
  });
  parent.ping(here.sendPort, priority: Isolate.immediate);
}
