// How well guessing networks know what the opponent really holds, on records of guess_games.dart; no games are played.
// guess_records_check FILES_PREFIX[,PREFIX..] JOBS GUESSER.. (env FASTNET; ROWS: only so many positions of each file). Where we could knock: undercuts expected against real,
// by our own turn; `can knock`: the opponent has 10 points or fewer, over all positions from own turn 7. Whole games are the unit.
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';

import 'src/opponent_memory.dart';

const _deals = 100, _inputs = guessInputs + memoryInputs, _size = _inputs + 16;
const _known = 3 * 52, _unseen = 4 * 52, _discards = 52 * 21 + 4;

/// Env DUMP: a line per position from own turn 7: file, guesser, game, turn, chance that the opponent can knock, whether it can, memory.
final _dump = Platform.environment.containsKey('DUMP');

int _bits(Uint8List row, int at) {
  var b = 0;
  for (var i = 0; i < 52; i++) {
    if (row[at + i] != 0) b |= 1 << i;
  }
  return b;
}

/// Per guesser and line of the report: per game [n, expected, real].
typedef _Sums = Map<String, Map<int, List<double>>>;

List<_Sums> _work(List<String> files, List<String> guessers, int job, int jobs) {
  final nets = [for (final g in guessers) loadGuesser(g)];
  final sums = <_Sums>[for (final _ in guessers) {}];
  for (final path in files) {
    final file = File(path).openSync();
    final count = min(file.lengthSync() ~/ _size, int.parse(Platform.environment['ROWS'] ?? '999999999'));
    final from = count * job ~/ jobs, to = count * (job + 1) ~/ jobs;
    file.setPositionSync(from * _size);
    for (var n = from; n < to; n++) {
      final row = file.readSync(_size);
      // Both players' discards so far, over 30: a full turn is two.
      final turn = (row[_discards] / 250 * 30 / 2).round();
      final hand = _bits(row, 0), known = _bits(row, _known), unseen = _bits(row, _unseen);
      final cards = bitsToCards(hand);
      final hidden = ByteData.sublistView(row).getInt64(_inputs, Endian.little), seed = ByteData.sublistView(row).getInt64(_inputs + 8, Endian.little);
      if (hidden == 0) continue;
      int? knock;
      if (cards.length == 11) {
        var low = 99;
        for (final c in cards) {
          final rest = hand & ~cardsToBits([c]), points = deadwoodOf(rest);
          if (points < low) (low, knock) = (points, rest);
        }
        if (low == 0 || low > 10) knock = null;
      }
      if (knock == null && turn < 7) continue;
      final x = Float64List.fromList([for (var i = 0; i < _inputs; i++) row[i] / 250]);
      bool under(int h) => scoreHand(knocker: 0, knockerHand: bitsToCards(knock!), defenderHand: bitsToCards(h), kind: EndKind.knock).undercut;
      final real = known | hidden;
      for (final (i, net) in nets.indexed) {
        final (hands, _) = net.deal(Float64List.sublistView(x, 0, net.inputs - 53), known: known, unseen: unseen, missing: 10 - bitsToCards(known).length, count: _deals, seed: seed * 1000 + n);
        void add(String line, bool Function(int) test) {
          final s = sums[i].putIfAbsent(line, () => {}).putIfAbsent(seed, () => [0, 0, 0]);
          s[0]++;
          s[1] += hands.where(test).length / _deals;
          if (test(real)) s[2]++;
        }

        if (_dump && turn >= 7) {
          stdout.writeln(['#', path.split('/').last.split('-')..removeLast(), i, seed, turn, hands.where((h) => deadwoodOf(h) <= 10).length / _deals, deadwoodOf(real) <= 10 ? 1 : 0, ...x.sublist(guessInputs)].map((v) => v is List ? v.join('-') : '$v').join('\t'));
        }
        if (turn >= 7) add('can knock, turn 7+', (h) => deadwoodOf(h) <= 10);
        if (knock != null) add(switch (turn) { < 7 => 'undercut, turn 0-6', < 10 => 'undercut, turn 7-9', _ => 'undercut, turn 10+' }, under);
      }
    }
    file.closeSync();
  }
  return sums;
}

Future<void> main(List<String> args) async {
  final [prefixes, jobsText, ...guessers] = args;
  final jobs = int.parse(jobsText);
  for (final prefix in prefixes.split(',')) {
    final at = File(prefix), name = at.uri.pathSegments.last;
    final files = [for (final f in at.parent.listSync()) if (f.uri.pathSegments.last.startsWith('$name-') && f.path.endsWith('.bin')) f.path]..sort();
    final parts = await Future.wait([for (var j = 0; j < jobs; j++) Isolate.run(() => _work(files, guessers, j, jobs))]);
    for (final (i, g) in guessers.indexed) {
      for (final line in ['undercut, turn 0-6', 'undercut, turn 7-9', 'undercut, turn 10+', 'can knock, turn 7+']) {
        final games = <int, List<double>>{};
        for (final p in parts) {
          (p[i][line] ?? const {}).forEach((seed, s) {
            final t = games.putIfAbsent(seed, () => [0, 0, 0]);
            for (var k = 0; k < 3; k++) {
              t[k] += s[k];
            }
          });
        }
        double sum(int k) => games.values.fold(0, (t, s) => t + s[k]);
        final n = sum(0), gap = (sum(2) - sum(1)) / n;
        final error = 1.96 * sqrt(games.values.fold(0.0, (t, s) => t + pow(s[2] - s[1] - gap * s[0], 2))) / n;
        String p(double v) => (100 * v).toStringAsFixed(1).padLeft(5);
        print('$name $line  ${g.split('/').reversed.take(2).join(' of ')}: n ${n.round()}  expected ${p(sum(1) / n)}%  real ${p(sum(2) / n)}%  gap ${p(gap)} ± ${p(error)}');
      }
    }
  }
}
