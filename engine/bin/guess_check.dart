// SPIKE: checks the guessing network on position lines.
//  1. Calibration: unseen cards grouped by the chance the network gives them,
//     against how often the opponent really holds them.
//  2. Neighbours: unseen cards next to one the opponent refused, threw or
//     took (same rank, or same suit and one rank apart): how often it really
//     holds them, what the network says, and what a blind guess says.
//  3. Blanking: the same positions with parts of the opponent's history
//     zeroed; mean log chance of the real hand above random dealing, and
//     expected share of hidden cards right.
//
//   dart run bin/guess_check.dart positions.jsonl guess.json <step>
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:gin_engine/src/hand_guess.dart';
import 'package:gin_engine/src/opponent_reading.dart';

// Blocks per kind (see guessFeatures): all-turns 1 and 0.8^age, then the
// block of each of the last 3 turns.
const _thrown = [6, 7, 12, 15, 18];
const _refused = [8, 9, 13, 16, 19];
const _taken = [10, 11, 14, 17, 20];
const _blanks = {
  'full': <int>[],
  'no refused': [..._refused, 5],
  'no thrown': _thrown,
  'no taken': _taken,
  'no history': [5, ..._thrown, ..._refused, ..._taken],
};

int _neighbours(int cards) {
  var out = 0;
  for (var rest = cards; rest != 0; rest &= rest - 1) {
    final i = (rest & -rest).bitLength - 1;
    final suit = i ~/ 13, rank = i % 13;
    for (var s = 0; s < 4; s++) {
      out |= 1 << (s * 13 + rank);
    }
    if (rank > 0) out |= 1 << (suit * 13 + rank - 1);
    if (rank < 12) out |= 1 << (suit * 13 + rank + 1);
  }
  return out & ~cards;
}

Future<void> main(List<String> args) async {
  final net = NetWeights.load(
    args[1],
    inputs: guessInputs,
    outputs: guessOutputs,
  );
  final step = int.parse(args[2]);
  final bins = List.generate(10, (_) => [0.0, 0.0, 0.0]); // n, sum p, held
  final near = <String, List<double>>{}; // n, held, net, blind
  final blank = <String, List<double>>{}; // log, right
  var n = 0;
  final lines = await File(args[0]).readAsLines();
  for (var at = 0; at < lines.length; at += step) {
    final s = stateFromPositionLine(
      jsonDecode(lines[at]) as Map<String, Object?>,
    );
    final view = viewFor(s, s.turn);
    final known = cardsToBits(knownOpponentCards(view));
    final unseen = unseenCards(view);
    final real = cardsToBits(s.hands[1 - s.turn]) & ~known;
    final missing = 10 - bitsToCards(known).length;
    if (missing == 0) continue;
    final blind = missing / bitsToCards(unseen).length;
    final uniform = HandDealer(
      known: known,
      unseen: unseen,
      outputs: List.filled(52, 0),
    ).logChance(real | known);
    final x = guessFeatures(view);
    for (final MapEntry(:key, value: blocks) in _blanks.entries) {
      final y = Float64List.fromList(x);
      for (final b in blocks) {
        y.fillRange(b * 52, b * 52 + 52, 0);
      }
      final dealer = HandDealer(
        known: known,
        unseen: unseen,
        outputs: net.forward(y),
      );
      final p = dealer.chances();
      var right = 0.0;
      for (var rest = real; rest != 0; rest &= rest - 1) {
        right += p[(rest & -rest).bitLength - 1];
      }
      final sums = blank.putIfAbsent(key, () => [0, 0]);
      sums[0] += dealer.logChance(real | known) - uniform;
      sums[1] += right / missing;
      if (key != 'full') continue;
      for (var rest = unseen; rest != 0; rest &= rest - 1) {
        final i = (rest & -rest).bitLength - 1;
        final held = real >> i & 1;
        final bin = bins[min(9, (p[i] * 10).floor())];
        bin[0]++;
        bin[1] += p[i];
        bin[2] += held;
      }
      var thrown = 0, refused = 0, taken = 0;
      for (final t in opponentTurns(view)) {
        thrown |= t.thrown;
        refused |= t.refused;
        taken |= t.taken;
      }
      final groups = {
        'next to refused': _neighbours(refused),
        'next to thrown': _neighbours(thrown),
        'next to taken': _neighbours(taken),
        'all unseen': unseen,
      };
      for (final MapEntry(key: name, value: cards) in groups.entries) {
        final sums = near.putIfAbsent(name, () => [0, 0, 0, 0]);
        for (var rest = cards & unseen; rest != 0; rest &= rest - 1) {
          final i = (rest & -rest).bitLength - 1;
          sums[0]++;
          sums[1] += real >> i & 1;
          sums[2] += p[i];
          sums[3] += blind;
        }
      }
    }
    n++;
  }
  String pc(double v) => '${(100 * v).toStringAsFixed(1)}%';
  stdout.writeln('$n positions\n\n1. calibration (unseen cards)');
  stdout.writeln('chance     cards   net says  really held');
  for (final (i, [count, p, held]) in bins.indexed) {
    if (count == 0) continue;
    stdout.writeln(
      '${i * 10}–${i * 10 + 10}%'.padRight(10) +
          count.toInt().toString().padLeft(6) +
          pc(p / count).padLeft(11) +
          pc(held / count).padLeft(13),
    );
  }
  stdout.writeln('\n2. neighbours (same rank, or same suit ±1)');
  stdout.writeln('group               cards  really held  net says  blind');
  for (final MapEntry(:key, value: [count, held, p, b]) in near.entries) {
    stdout.writeln(
      key.padRight(18) +
          count.toInt().toString().padLeft(7) +
          pc(held / count).padLeft(13) +
          pc(p / count).padLeft(10) +
          pc(b / count).padLeft(7),
    );
  }
  stdout.writeln('\n3. blanking inputs (log chance above random; cards right)');
  for (final MapEntry(:key, value: [lg, right]) in blank.entries) {
    stdout.writeln(
      key.padRight(12) +
          (lg / n).toStringAsFixed(3).padLeft(8) +
          pc(right / n).padLeft(8),
    );
  }
}
