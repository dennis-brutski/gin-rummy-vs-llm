// Compares ways to deal the opponent's hand on position lines it reads: at
// random, as the Teacher does today (imagineHand), by the guessing network,
// and by the network weighted by surprise as imagineHand weights. For every
// [step]th position from [offset] prints one JSON line of sums: cards of the
// real hand dealt, dealt deadwood, and log chance of the real hand above
// random dealing (estimated for the two that weight by surprise).
//
//   dart run bin/guess_test.dart positions.jsonl guess.json <step> <offset>
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:gin_engine/src/hand_guess.dart';
import 'package:gin_engine/src/opponent_reading.dart';

const _deals = 30;
const _samples = 300;

Future<void> main(List<String> args) async {
  final net = NetWeights.load(
    args[1],
    inputs: guessInputs,
    outputs: guessOutputs,
  );
  final step = int.parse(args[2]);
  final offset = int.parse(args[3]);
  final random = Random(offset);
  final sums = <String, double>{};
  void add(String key, num v) => sums[key] = (sums[key] ?? 0) + v;
  var n = 0;
  final lines = await File(args[0]).readAsLines();
  for (var at = offset; at < lines.length; at += step) {
    final line = jsonDecode(lines[at]) as Map<String, Object?>;
    final s = stateFromPositionLine(line);
    final view = viewFor(s, s.turn);
    final known = cardsToBits(knownOpponentCards(view));
    final unseen = unseenCards(view);
    final real = cardsToBits(s.hands[1 - s.turn]);
    final missing = 10 - bitsToCards(known).length;
    if (missing == 0) continue;
    final turns = opponentTurns(view);
    final dealer = HandDealer(
      known: known,
      unseen: unseen,
      outputs: net.forward(guessFeatures(view)),
    );
    final atRandom = HandDealer(
      known: known,
      unseen: unseen,
      outputs: List.filled(52, 0),
    );
    int weighted(int Function() deal) {
      final hands = [for (var i = 0; i < 60; i++) deal()];
      final weights = [
        for (final h in hands) pow(0.1, surpriseOf(h, turns)).toDouble(),
      ];
      var rest = random.nextDouble() * weights.reduce((a, b) => a + b);
      for (final (i, h) in hands.indexed) {
        rest -= weights[i];
        if (rest < 0) return h;
      }
      return hands.last;
    }

    final ways = <String, int Function()>{
      'random': () => atRandom.deal(random),
      'today': () => imagineHand(
        known: known,
        unseen: unseen,
        turns: turns,
        random: random,
      ),
      'net': () => dealer.deal(random),
      'net+surprise': () => weighted(() => dealer.deal(random)),
    };
    for (final MapEntry(:key, value: deal) in ways.entries) {
      for (var i = 0; i < _deals; i++) {
        final hand = deal();
        add('$key hits', bitsToCards(hand & real & ~known).length / missing);
        add('$key deadwood', deadwoodOf(hand));
      }
    }
    add('real deadwood', deadwoodOf(real) * _deals);

    // Log chances of the real hand, above random dealing.
    final uniform = atRandom.logChance(real);
    double average(int Function() deal) {
      var sum = 0.0;
      for (var i = 0; i < _samples; i++) {
        sum += pow(0.1, surpriseOf(deal(), turns));
      }
      return sum / _samples;
    }

    final penalty = surpriseOf(real, turns) * log(0.1);
    add('today log', penalty - log(average(ways['random']!)));
    add('net log', dealer.logChance(real) - uniform);
    add(
      'net+surprise log',
      dealer.logChance(real) - uniform + penalty - log(average(ways['net']!)),
    );
    add('turns', turns.length);
    n++;
  }
  stdout.writeln(jsonEncode({'positions': n, ...sums}));
}
