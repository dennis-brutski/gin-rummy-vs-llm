// The positions command of bin/positions.dart.
import 'dart:io';

import 'package:gin_engine/cli.dart';
import 'package:gin_engine/gin_engine.dart';

import 'spread.dart';
import 'teacher_option.dart';

final _usage =
    'usage: dart run bin/positions.dart --out file.jsonl [--set eval|train] '
    '[--count N] [--seed S] [--teacher $teacherOptionHelp] [--jobs N]\n'
    'Game seeds 9000000 to 9999999 are kept for evaluation: --set eval needs '
    'all its game seeds (--seed to --seed + --count - 1) there, --set train '
    'needs them below 9000000.';

/// The first game seed kept for evaluation.
const _evalStart = 9000000;
const _evalEnd = 9999999;

/// Games each isolate plays per batch of a training set.
const _gamesPerJob = 16;

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; returns the exit code.
Future<int> positionsCommand(
  List<String> args,
  StringSink out,
  StringSink err,
) async {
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
    err
      ..writeln(e.message)
      ..writeln(_usage);
    return 64;
  }
  final set = opts['set'] ?? 'eval';
  final train = set == 'train';
  final count = int.tryParse(opts['count'] ?? '2000');
  final seed = int.tryParse(opts['seed'] ?? (train ? '1' : '$_evalStart'));
  final path = opts['out'];
  final teacherName = opts['teacher'];
  final teacher = teacherName == null ? null : teacherOption(teacherName);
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
      (teacherName != null && teacher == null) ||
      jobs == null ||
      jobs < 1) {
    err.writeln(_usage);
    return 64;
  }

  final List<String> lines;
  if (train) {
    final kept = await _selectTraining(count, seed, jobs);
    if (kept == null) {
      err.writeln(
        'Not $count positions from games below seed $_evalStart; '
        'seeds from $_evalStart on are kept for evaluation. No file written.',
      );
      return 1;
    }
    lines = await spread(
      jobs,
      kept.length,
      (i) async => positionJson(kept[i].$1, kept[i].$2, teacher: teacher),
    );
    err.writeln(
      '${kept.last.$1.seed - seed + 1} games played, '
      '${kept.length} positions, '
      '${kept.where((p) => offersKnockOrGin(p.$2)).length} offer a knock or gin',
    );
  } else {
    lines = await spread(
      jobs,
      count,
      (i) => positionLine(seed + i, teacher: teacher),
    );
  }
  final file = File(path).openWrite();
  for (final line in lines) {
    file.writeln(line);
  }
  await file.close();
  return 0;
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
    final batch = await spread(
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
