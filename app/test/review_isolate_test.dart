import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/review_isolate.dart';
import 'package:gin_app/src/models/search_isolate.dart';
import 'package:gin_engine/gin_engine.dart';

import 'support/positions.dart';

/// A network of one layer with small random weights, in the app's format.
class _SmallNet implements NetSource {
  _SmallNet(this.inputs, this.outputs, {this.before});

  @override
  final int inputs;
  @override
  final int outputs;

  /// Runs before the read.
  final Future<void> Function()? before;

  @override
  Future<ByteData> bytes() async {
    await before?.call();
    final random = Random(1);
    final numbers = (inputs + 1) * outputs;
    final data = ByteData(16 + 4 * numbers);
    for (final (i, char) in 'GNN1'.codeUnits.indexed) {
      data.setUint8(i, char);
    }
    data
      ..setUint32(4, 1, Endian.little)
      ..setUint32(8, outputs, Endian.little)
      ..setUint32(12, inputs, Endian.little);
    for (var i = 0; i < numbers; i++) {
      data.setFloat32(16 + 4 * i, random.nextDouble() - .5, Endian.little);
    }
    return data;
  }

  Future<NetWeights> parsed() async => NetWeights.fromBytes(
    Uint8List.sublistView(await bytes()),
    inputs: inputs,
    outputs: outputs,
  );
}

/// Bytes that are no network.
class _BrokenNet extends _SmallNet {
  _BrokenNet() : super(netInputs, netOutputs);

  @override
  Future<ByteData> bytes() async => ByteData(100);
}

void main() {
  final tasks = HandToReview.fromGame(
    greedyFirstHand.seed,
    greedyFirstHand.actions,
    handNo: 1,
    seat: 0,
  ).tasks;
  final dealing = _SmallNet(dealInputs, dealOutputs);

  ReviewIsolate isolate({NetSource? net, int cores = 2}) {
    final run = ReviewIsolate(
      net: net ?? _SmallNet(netInputs, netOutputs),
      dealing: dealing,
      cores: cores,
    );
    addTearDown(run.close);
    return run;
  }

  test('gives the answers of the engine, on any number of cores', () async {
    final playouts = ReviewPlayouts(
      net: await _SmallNet(netInputs, netOutputs).parsed(),
      dealing: await dealing.parsed(),
    );
    final some = tasks.sublist(0, 5);
    final expected = some.map(playouts.answer).toList();
    for (final cores in [1, 3]) {
      final run = isolate(cores: cores);
      expect(await run.answers(some.sublist(0, 3)), expected.sublist(0, 3));
      expect(await run.answers(some.sublist(3)), expected.sublist(3));
    }
  });

  test('closed, it answers null: before, during and after its work', () async {
    final reading = Completer<void>();
    final before = isolate(
      net: _SmallNet(netInputs, netOutputs, before: () => reading.future),
    );
    final unread = before.answers(tasks);
    await pumpEventQueue();
    await before.close();
    expect(await unread, isNull);
    reading.complete();
    await pumpEventQueue();

    final during = isolate();
    await during.answers([tasks.first]);
    final unanswered = during.answers(tasks);
    await during.close();
    expect(await unanswered, isNull);
    expect(await during.answers(tasks), isNull);
  });

  test('networks that cannot be read are an error', () async {
    await expectLater(
      isolate(net: _BrokenNet()).answers(tasks),
      throwsA(anything),
    );
    final missing = _SmallNet(
      netInputs,
      netOutputs,
      before: () => throw StateError('no file'),
    );
    await expectLater(isolate(net: missing).answers(tasks), throwsStateError);
  });
}
