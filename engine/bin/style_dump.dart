// For train/net/style_fit.py: how good the guessed hands of the opponent are against its real one, on records of guess_games.dart.
// style_dump JOBS GUESSER FILE.. (env FASTNET). A line per position from own turn 4: file, game, hand of the game, turn, whether we
// ended that hand (1), the opponent did (0) or neither (-1), the points of the opponent's real hand, then of 100 guessed ones.
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';

import 'src/fast_net.dart';
import 'src/opponent_memory.dart';

const _inputs = guessInputs + memoryInputs, _size = _inputs + 16, _deals = 100, _discards = 52 * 21 + 4;

int _bits(Uint8List row, int at) {
  var b = 0;
  for (var i = 0; i < 52; i++) {
    if (row[at + i] != 0) b |= 1 << i;
  }
  return b;
}

String _dump(String path, int address, int inputs) {
  final net = FastNet.at(address, inputs: inputs, outputs: guessOutputs);
  final rows = File(path).readAsBytesSync();
  final name = path.split('/').last.replaceFirst(RegExp(r'-\d+\.bin$'), '');
  final out = StringBuffer();
  var hand = <String>[], handNo = 0, game = -1, thrown = 0, before = Uint8List(0);
  void close(int ended) {
    for (final line in hand) {
      out.writeln(line.replaceFirst('?', '$ended'));
    }
    hand = [];
  }

  for (var at = 0; at + _size <= rows.length; at += _size) {
    final row = Uint8List.sublistView(rows, at, at + _size), tail = ByteData.sublistView(row);
    final hidden = tail.getInt64(_inputs, Endian.little), seed = tail.getInt64(_inputs + 8, Endian.little);
    final memory = Uint8List.sublistView(row, guessInputs, guessInputs + memoryInputs);
    if (seed != game) {
      close(-1);
      (game, handNo) = (seed, 0);
    } else if (row[_discards] < thrown || memory.join() != before.join()) {
      // Who ended the hand: the memory counts the opponent's ends in its second number and ours in its fifth (up to 6 each).
      close(memory[4] > before[4] ? 1 : memory[1] > before[1] ? 0 : -1);
      handNo++;
    }
    (thrown, before) = (row[_discards], memory);
    final turn = (row[_discards] / 250 * 30 / 2).round();
    if (turn < 4 || hidden == 0) continue;
    final known = _bits(row, 3 * 52), missing = 10 - bitsToCards(known).length;
    final x = Float64List.fromList([for (var i = 0; i < inputs - 53; i++) row[i] / 250]);
    final (hands, _) = net.deal(x, known: known, unseen: _bits(row, 4 * 52), missing: missing, count: _deals, seed: seed * 1000 + at ~/ _size);
    hand.add([name, seed, handNo, turn, '?', deadwoodOf(known | hidden), for (final h in hands) deadwoodOf(h)].join('\t'));
  }
  close(-1);
  return out.toString();
}

Future<void> main(List<String> args) async {
  final [jobs, guesser, ...files] = args;
  final net = loadGuesser(guesser);
  final (address, inputs) = (net.address, net.inputs);
  var next = 0;
  await Future.wait([
    for (var j = 0; j < min(int.parse(jobs), files.length); j++)
      () async {
        while (next < files.length) {
          final f = files[next++];
          stdout.write(await Isolate.run(() => _dump(f, address, inputs)));
        }
      }(),
  ]);
}
