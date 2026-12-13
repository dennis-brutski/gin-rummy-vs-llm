// Writes positions, one JSON object per line. The same arguments always give
// the same file, for any number of --jobs. With --teacher each line also has
// the Teacher's action and its value for every legal one, from that many deals.
//
// --set eval (the default): one decision from each of --count Greedy against
// Careful games, game seeds from --seed (default 9000000); every game seed
// must lie in 9000000 to 9999999.
//
// --set train: games of Careful and Patient with some random moves, game seeds
// from --seed (default 1) on, up to 8 decisions each, until --count positions
// are kept: no two alike, at least a fifth offering a knock or gin. Game seeds
// must stay below 9000000: reaching it stops with exit code 1 and no file.
//
//   dart run bin/positions.dart --count 2000 --seed 9000000
//       --out positions.jsonl [--set eval|train] [--teacher 160] [--jobs N]
import 'dart:io';
import 'dart:isolate';

import 'package:gin_engine/gin_engine.dart';

import 'src/options.dart';

const _usage =
    'usage: dart run bin/positions.dart --out file.jsonl [--set eval|train] '
    '[--count N] [--seed S] [--teacher <deals, at least 2>] [--jobs N]\n'
    'Game seeds 9000000 to 9999999 are kept for evaluation: --set eval needs '
    'all its game seeds (--seed to --seed + --count - 1) there, --set train '
    'needs them below 9000000.';

/// The first game seed kept for evaluation.
const _evalStart = 9000000;
const _evalEnd = 9999999;

/// Games each isolate plays per batch of a training set.
const _gamesPerJob = 16;

Future<void> main(List<String> args) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {
      'set',
      'count',
      'seed',
      'out',
      'teacher',
      'jobs',
    });
  } on FormatException catch (e) {
    stderr
      ..writeln(e.message)
      ..writeln(_usage);
    exitCode = 64;
    return;
  }
  final set = opts['set'] ?? 'eval';
  final train = set == 'train';
  final count = int.tryParse(opts['count'] ?? '2000');
  final seed = int.tryParse(opts['seed'] ?? (train ? '1' : '$_evalStart'));
  final path = opts['out'];
  final deals = int.tryParse(opts['teacher'] ?? '');
  final jobs = int.tryParse(opts['jobs'] ?? '${Platform.numberOfProcessors}');
  if (!{'eval', 'train'}.contains(set) ||
      count == null ||
      count < 1 ||
      seed == null ||
      seed < 0 ||
      (train
          ? seed >= _evalStart
          : seed < _evalStart || seed + count - 1 > _evalEnd) ||
      path == null ||
      (opts.containsKey('teacher') && (deals == null || deals < 2)) ||
      jobs == null ||
      jobs < 1) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }

  final List<String> lines;
  if (train) {
    final kept = await _selectTraining(count, seed, jobs);
    if (kept == null) {
      stderr.writeln(
        'Not $count positions from games below seed $_evalStart; '
        'seeds from $_evalStart on are kept for evaluation. No file written.',
      );
      exitCode = 1;
      return;
    }
    lines = await _spread(
      jobs,
      kept.length,
      (i) async => positionJson(kept[i].$1, kept[i].$2, teacherDeals: deals),
    );
    stderr.writeln(
      '${kept.last.$1.seed - seed + 1} games played, '
      '${kept.length} positions, '
      '${kept.where((p) => offersKnockOrGin(p.$2)).length} offer a knock or gin',
    );
  } else {
    lines = await _spread(
      jobs,
      count,
      (i) => positionLine(seed + i, teacherDeals: deals),
    );
  }
  final out = File(path).openWrite();
  for (final line in lines) {
    out.writeln(line);
  }
  await out.close();
}

/// The training positions from game seeds [seed] on, or null if the game
/// seeds would reach [_evalStart] first.
Future<List<(GameState, List<Action>)>?> _selectTraining(
  int count,
  int seed,
  int jobs,
) async {
  final candidates = <(GameState, List<Action>)>[];
  var next = seed;
  while (next < _evalStart) {
    final end = (next + jobs * _gamesPerJob).clamp(next, _evalStart);
    final first = next;
    final batch = await _spread(
      jobs,
      end - first,
      (i) => trainingCandidates(first + i),
    );
    for (final game in batch) {
      candidates.addAll(game);
    }
    next = end;
    final kept = selectTraining(candidates, count);
    if (kept.length == count) return kept;
  }
  return null;
}

/// `item(0)` to `item(n - 1)` in order, worked out across [jobs] isolates.
Future<List<T>> _spread<T>(
  int jobs,
  int n,
  Future<T> Function(int i) item,
) async {
  final parts = await Future.wait([
    for (var job = 0; job < jobs; job++)
      Isolate.run(
        () async => [for (var i = job; i < n; i += jobs) await item(i)],
      ),
  ]);
  return [for (var i = 0; i < n; i++) parts[i % jobs][i ~/ jobs]];
}
