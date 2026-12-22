import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

import '../bin/src/self_play_command.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('self_play'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// A one-layer network that throws its highest card and ends the hand as
  /// soon as it can, whatever its inputs.
  String simpleNet() {
    final head = ByteData(16)
      ..setUint32(4, 1, Endian.little)
      ..setUint32(8, netOutputs, Endian.little)
      ..setUint32(12, netInputs, Endian.little);
    final biases = Float32List.fromList([
      for (var i = 0; i < netOutputs; i++)
        if (i < 3) 0 else if (i < 55) (i - 3) % 13 / 13 else 2,
    ]);
    final file = File('${dir.path}/simple.gnn')
      ..writeAsBytesSync([
        ...ascii.encode('GNN1'),
        ...head.buffer.asUint8List(4),
        ...Uint8List(4 * netOutputs * netInputs),
        ...Uint8List.sublistView(biases),
      ]);
    return file.path;
  }

  Future<Map<String, Object?>> run(List<String> more) async {
    final out = StringBuffer();
    final code = await selfPlayCommand(
      ['--net', simpleNet(), '--seed', '1', ...more],
      out,
      StringBuffer(),
    );
    expect(code, 0);
    return jsonDecode(out.toString()) as Map<String, Object?>;
  }

  test('records every decision of both seats, and what one seat gains the '
      'other loses', () async {
    final result = await run([
      ...['--games', '2', '--jobs', '1', '--out', dir.path],
    ]);
    final bytes = File('${dir.path}/0.bin').readAsBytesSync();
    final [decisions, inputs, moves] = Uint32List.sublistView(bytes, 0, 12);
    expect(decisions, greaterThan(0));
    expect(result['decisions'], decisions);
    expect(bytes.length, 12 + 6 * inputs + 13 * decisions + moves);
    final gains = Float32List.sublistView(
      bytes,
      12 + 4 * inputs + 4 * decisions,
      12 + 4 * inputs + 8 * decisions,
    );
    expect(gains.any((g) => g != 0), isTrue);
    expect(gains.reduce((a, b) => a + b), closeTo(0, 1e-4));
  });

  test('without --out, the same network wins one of the two games of each '
      'deal', () async {
    final net = simpleNet();
    final result = await run([
      ...['--games', '4', '--jobs', '2', '--opponents', net],
    ]);
    expect(result['wins'], 2);
  });
}
