import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';

/// The file of a network from [inputs] to [outputs] numbers, in the format of
/// [NetWeights.fromBytes].
abstract interface class NetSource {
  int get inputs;
  int get outputs;

  /// Reads the file.
  Future<ByteData> bytes();
}

/// Makes the engine's player in the background isolate from its seed and the
/// weights it needs.
typedef NewSearchPlayer = NetSearchPlayer Function(
  int seed,
  List<NetWeights> nets,
);

/// An isolate that lives on between decisions and keeps the networks it was
/// given: it gets the bytes of each [NetSource] once and reads the numbers
/// itself, so that the isolate of the screen does neither again.
///
/// It starts with the first question. When it ends, whoever waits for it gets
/// the error, and the next question starts a new one.
final class SearchIsolate {
  /// The one all bots of the app share, and with it the networks.
  static final shared = SearchIsolate();

  _Running? _running;

  /// What [NetSearchPlayer.lookAhead] finds with the player that [newPlayer]
  /// makes from [seed] and the weights of [nets], in that order. [newPlayer]
  /// goes to the isolate, so it may hold nothing of the app.
  ///
  /// Once [stop] completes, the search ends and the answer is null.
  Future<LookAhead?> lookAhead(
    PlayerView view,
    List<Action> legal, {
    required List<NetSource> nets,
    required NewSearchPlayer newPlayer,
    required int seed,
    Future<void>? stop,
  }) async {
    var running = _running;
    if (running == null || running.ended) running = _running = _Running();
    return running.lookAhead(view, legal, nets, newPlayer, seed, stop);
  }
}

/// What the isolate is told. Each message but [_Stop] is answered with its
/// `id`.
sealed class _Message {
  const _Message(this.id);
  final int id;
}

/// Keep this network under the message's id.
final class _Keep extends _Message {
  const _Keep(super.id, this.bytes, this.inputs, this.outputs);
  final TransferableTypedData bytes;
  final int inputs;
  final int outputs;
}

/// Look ahead with the networks kept under [nets].
final class _Look extends _Message {
  const _Look(
    super.id,
    this.view,
    this.legal,
    this.nets,
    this.newPlayer,
    this.seed,
  );
  final PlayerView view;
  final List<Action> legal;
  final List<int> nets;
  final NewSearchPlayer newPlayer;
  final int seed;
}

/// End the search that the message with this id asked for.
final class _Stop extends _Message {
  const _Stop(super.id);
}

/// An answer; with an [error], the text of it and of its trace.
typedef _Answer = ({int id, Object? answer, (String, String)? error});

/// One isolate, as the isolate that started it sees it.
final class _Running {
  _Running() {
    _port.listen(_hear);
    Isolate.spawn(
      _serve,
      (parent: Isolate.current, answers: _port.sendPort),
      onError: _port.sendPort,
      onExit: _port.sendPort,
      debugName: 'bots',
    ).then((_) {}, onError: _end);
  }

  final _port = ReceivePort();

  /// Where it takes messages, once it has started.
  final _messages = Completer<SendPort>();
  final _waiting = <int, Completer<Object?>>{};

  /// The id under which it keeps each network, once it has read it.
  final _nets = <NetSource, Future<int>>{};
  int _lastId = 0;
  bool ended = false;

  Future<LookAhead?> lookAhead(
    PlayerView view,
    List<Action> legal,
    List<NetSource> nets,
    NewSearchPlayer newPlayer,
    int seed,
    Future<void>? stop,
  ) async {
    var stopped = false;
    void Function()? tellStop;
    unawaited(
      stop?.then((_) {
        stopped = true;
        tellStop?.call();
      }),
    );
    final kept = [for (final net in nets) await _keep(net)];
    final messages = await _started();
    if (stopped) return null;
    final id = ++_lastId;
    final answer = _ask(
      messages,
      _Look(id, view, legal, kept, newPlayer, seed),
    );
    tellStop = () => messages.send(_Stop(id));
    final look = await answer;
    return stopped ? null : look as LookAhead?;
  }

  /// Gives it [net] unless it has it. After a failure the next call tries
  /// again.
  Future<int> _keep(NetSource net) async {
    final keeping = _nets[net] ??= _send(net);
    try {
      return await keeping;
    } catch (_) {
      if (identical(_nets[net], keeping)) _nets.remove(net);
      rethrow;
    }
  }

  Future<int> _send(NetSource net) async {
    final data = await net.bytes();
    final messages = await _started();
    final id = ++_lastId;
    final bytes = TransferableTypedData.fromList([data]);
    await _ask(messages, _Keep(id, bytes, net.inputs, net.outputs));
    return id;
  }

  /// Where to send messages; fails once it has ended.
  Future<SendPort> _started() async {
    final messages = await _messages.future;
    if (ended) throw StateError(_endedText);
    return messages;
  }

  Future<Object?> _ask(SendPort messages, _Message message) {
    final answer = _waiting[message.id] = Completer<Object?>();
    messages.send(message);
    return answer.future;
  }

  void _hear(Object? told) {
    switch (told) {
      case final SendPort messages:
        _messages.complete(messages);
      case (
        :final int id,
        :final Object? answer,
        :final (String, String)? error,
      ):
        final waiting = _waiting.remove(id);
        if (error case (final text, final trace)) {
          waiting?.completeError(RemoteError(text, trace));
        } else {
          waiting?.complete(answer);
        }
      case [final Object error, final Object? trace]:
        _end(RemoteError('$error', '$trace'));
      case null:
        _end(StateError(_endedText));
    }
  }

  static const _endedText = 'the background isolate ended';

  /// Fails whoever waits, with [error].
  void _end(Object error) {
    if (ended) return;
    ended = true;
    _port.close();
    // Nobody may wait for the start.
    if (!_messages.isCompleted) {
      _messages.future.ignore();
      _messages.completeError(error);
    }
    for (final waiting in _waiting.values) {
      waiting.completeError(error);
    }
    _waiting.clear();
  }
}

/// What the isolate does. It ends with [parent], as when Android closes the
/// screen and keeps the process.
void _serve(({Isolate parent, SendPort answers}) start) {
  final (:parent, :answers) = start;
  endWith(parent);
  final nets = <int, NetWeights>{};
  final stops = <int, Completer<void>>{};

  Future<void> answer(int id, FutureOr<Object?> Function() work) async {
    _Answer told;
    try {
      told = (id: id, answer: await work(), error: null);
    } catch (error, trace) {
      told = (id: id, answer: null, error: ('$error', '$trace'));
    }
    answers.send(told);
  }

  Future<LookAhead?> look(_Look message) async {
    final stop = stops[message.id] = Completer<void>();
    try {
      final player = message.newPlayer(message.seed, [
        for (final id in message.nets) nets[id]!,
      ]);
      return await player.lookAhead(
        message.view,
        message.legal,
        stop: stop.future,
      );
    } on SearchStopped {
      return null;
    } finally {
      stops.remove(message.id);
    }
  }

  final messages = ReceivePort();
  answers.send(messages.sendPort);
  messages.listen((message) {
    switch (message as _Message) {
      case _Keep(:final id, :final bytes, :final inputs, :final outputs):
        answer(id, () {
          nets[id] = NetWeights.fromBytes(
            bytes.materialize().asUint8List(),
            inputs: inputs,
            outputs: outputs,
          );
          return null;
        });
      case final _Look message:
        answer(message.id, () => look(message));
      case _Stop(:final id):
        stops.remove(id)?.complete();
    }
  });
}
