import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';

import 'messages.dart';

/// Another bot did not answer a question with a legal move.
final class BotError implements Exception {
  const BotError(this.problem, {required this.question, this.answer});

  /// What is wrong.
  final String problem;

  /// The line it was sent.
  final String question;

  /// The line it answered; null if it did not.
  final String? answer;

  @override
  String toString() => [
    problem,
    'question: $question',
    if (answer != null) 'answer: $answer',
  ].join('\n');
}

/// A bot in a process of its own, for one game. It gets the messages of
/// `messages.dart`, one per line on its standard input, and answers a move
/// message with `{"move":"…"}`.
final class ProcessPlayer implements Player {
  ProcessPlayer._(this._process, this.name, this.limit) {
    const lines = LineSplitter();
    // Bytes that are no UTF-8 are shown in the error, not one themselves.
    const text = Utf8Decoder(allowMalformed: true);
    _process.stdout
        .transform(text)
        .transform(lines)
        .listen(
          (line) {
            final waiting = _waiting;
            _waiting = null;
            waiting == null ? _unasked ??= line : waiting.complete(line);
          },
          onDone: () {
            _outputEnded.complete();
            _waiting?.complete(null);
            _waiting = null;
          },
        );
    _process.stderr.transform(text).listen((more) {
      final all = _complaints + more;
      _complaints = all.substring(max(0, all.length - 2000));
    }, onDone: _errorsEnded.complete);
    // It may have ended when it is written to. Then there is no answer, which
    // is what counts.
    _process.stdin.done.ignore();
  }

  /// Runs [command] through `/bin/sh`. Without a [name] it is called by its
  /// command. An answer that takes longer than [limit] is none.
  static Future<ProcessPlayer> start(
    String command, {
    String? name,
    Duration limit = const Duration(seconds: 120),
  }) async => ProcessPlayer._(
    // In a process group of its own, so that [close] can end all that the
    // shell starts.
    await Process.start('setsid', ['/bin/sh', '-c', command]),
    name ?? command,
    limit,
  );

  final Process _process;

  @override
  final String name;

  final Duration limit;

  /// Who waits for the next line; null if nothing was asked.
  Completer<String?>? _waiting;

  /// The first line that came without a question.
  String? _unasked;

  /// The end of what it wrote on its standard error.
  var _complaints = '';
  final _outputEnded = Completer<void>();
  final _errorsEnded = Completer<void>();

  /// Throws a [BotError] unless the answer is one of [legal], in time.
  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    final question = jsonEncode(moveMessage(view, legal));
    Never refuse(String problem, [String? answer]) =>
        throw BotError(problem, question: question, answer: answer);

    if (_unasked case final line?) {
      refuse('It had answered before it was asked', line);
    }
    final String? answer;
    if (_outputEnded.isCompleted) {
      answer = null;
    } else {
      final waiting = _waiting = Completer();
      _process.stdin.writeln(question);
      try {
        answer = await waiting.future.timeout(limit);
      } on TimeoutException {
        refuse('no answer within ${limit.inSeconds} s');
      }
    }
    if (answer == null) {
      await _errorsEnded.future.timeout(_patience, onTimeout: () {});
      final said = _complaints.trim();
      refuse(
        'no answer: its output ended${said.isEmpty ? '' : '. It wrote:\n$said'}',
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(answer);
    } on FormatException {
      refuse('The answer is not JSON', answer);
    }
    if (decoded case {'move': final String id}) {
      for (final action in legal) {
        if (action.id == id) return Decision(action);
      }
      refuse('The answer is not a legal move', answer);
    }
    refuse('The answer has no "move"', answer);
  }

  /// Tells it how a hand ended.
  void handOver(GameState over) {
    if (_outputEnded.isCompleted) return;
    _process.stdin.writeln(jsonEncode(handOverMessage(over)));
  }

  static const _patience = Duration(seconds: 1);

  /// Ends the program and all it has started: it may end by itself when its
  /// input does, and is killed if it has not after a second.
  Future<void> close() => _closed ??= _close();
  Future<void>? _closed;

  Future<void> _close() async {
    // Not awaited: it never ends if the program does not read.
    _process.stdin.close().ignore();
    await _process.exitCode.timeout(_patience, onTimeout: () => -1);
    // The group, which outlives the shell if anything else in it does.
    Process.killPid(-_process.pid, ProcessSignal.sigkill);
    _process.kill(ProcessSignal.sigkill);
    await _process.exitCode;
    // Whatever it had started has let go of its output when it is gone.
    await _outputEnded.future.timeout(_patience, onTimeout: () {});
  }
}
