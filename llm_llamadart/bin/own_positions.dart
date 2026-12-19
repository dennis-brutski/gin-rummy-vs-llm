// Plays a local GGUF model in score mode against Careful (even game seeds) and
// Patient (odd), game seeds from --seed on, and writes up to 8 of the model's
// own decisions from each game, until --count positions are kept: no two
// alike, at least a fifth offering a knock or gin. One JSON object per line,
// without labels: engine/bin/label.dart adds the Teacher's. Each game prints a
// progress line and appends its kept positions to --out at once, so a run that
// stops early leaves the positions so far. Game seeds must stay below 9000000:
// reaching it stops with exit code 1, keeping the positions written.
//
//   dart run bin/own_positions.dart --model <path|url|hf://…> --count N
//       --seed S [--rules no|yes] --out positions.jsonl
//
// --device gpu runs the model on a GPU backend (CUDA or Vulkan): faster, but GPU
// arithmetic can differ slightly from the CPU's, so a rare move may differ from
// the phone's. Use it for speed (game tests, value lost), not exact replays.
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:gin_llm_llamadart/gin_llm_llamadart.dart';
import 'package:llamadart/llamadart.dart' show LlamaUnsupportedException;

const _usage =
    'usage: dart run bin/own_positions.dart '
    '--model <path|url|hf://owner/repo/file.gguf> --count N --seed S '
    '[--rules no|yes] --out positions.jsonl [--device cpu|gpu]';

Future<void> main(List<String> args) async {
  final Map<String, String> opts;
  try {
    opts = _parse(args);
  } on FormatException catch (e) {
    stderr
      ..writeln(e.message)
      ..writeln(_usage);
    exitCode = 64;
    return;
  }
  final modelUri = opts['model'];
  final count = int.tryParse(opts['count'] ?? '');
  final seed = int.tryParse(opts['seed'] ?? '');
  final withRules = _rules[opts['rules'] ?? 'no'];
  final device = opts['device'] ?? 'cpu';
  final gpu = _devices[device];
  final outPath = opts['out'];
  if (modelUri == null ||
      count == null ||
      count < 1 ||
      seed == null ||
      seed < 0 ||
      withRules == null ||
      gpu == null ||
      outPath == null) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }
  // A seed kept for evaluation stops here, before the model is loaded.
  try {
    checkTrainingSeed(seed);
  } on ArgumentError catch (e) {
    stderr.writeln('${e.message}. No file written.');
    exitCode = 1;
    return;
  }

  stderr.writeln('loading $modelUri on $device (the first run downloads it)');
  final LlamadartClient client;
  try {
    client = await LlamadartClient.load(modelUri, gpu: gpu);
  } on LlamaUnsupportedException catch (e) {
    stderr.writeln(e.message);
    exitCode = 1;
    return;
  }
  stderr.writeln('backend: ${client.backend}');
  final candidates = <(GameState, List<Action>)>[];
  var kept = <(GameState, List<Action>)>[];
  final wins = {'careful': 0, 'patient': 0};
  final games = {'careful': 0, 'patient': 0};
  var played = 0;
  final out = File(outPath).openWrite();
  final watch = Stopwatch()..start();
  try {
    for (var gameSeed = seed; kept.length < count; gameSeed++) {
      try {
        checkTrainingSeed(gameSeed);
      } on ArgumentError catch (e) {
        stderr.writeln(
          '${e.message}. Not $count positions from games below it, '
          'only ${kept.length}, in $outPath.',
        );
        exitCode = 1;
        return;
      }
      final player = _Recording(
        LlmPlayer(
          client: client,
          mode: AnswerMode.score,
          gameSeed: gameSeed,
          withRules: withRules,
        ),
      );
      var result = '';
      final game = await playerCandidates(
        player,
        gameSeed,
        onGameEnd: (record, seat) {
          final bot = record.players[1 - seat];
          games[bot] = games[bot]! + 1;
          final won = countsAsWin(record, seat, player.outcomes);
          if (won) wins[bot] = wins[bot]! + 1;
          result = won ? 'model won vs $bot' : 'lost to $bot';
        },
      );
      played++;
      candidates.addAll(game);
      // selectTraining never drops a position it kept before, so only the
      // new ones are written.
      final written = kept.length;
      kept = selectTraining(candidates, count);
      for (final (s, legal) in kept.skip(written)) {
        out.writeln(positionJson(s, legal));
      }
      await out.flush();
      stderr.writeln(
        'game $played seed $gameSeed: $result  '
        '${kept.length}/$count positions, '
        '${kept.where((p) => offersKnockOrGin(p.$2)).length} knock or gin  '
        '${(watch.elapsed.inSeconds / 60).toStringAsFixed(1)} min',
      );
    }
  } finally {
    await out.close();
    await client.dispose();
  }

  stderr
    ..writeln(
      '$played games played, ${kept.length} positions, '
      '${kept.where((p) => offersKnockOrGin(p.$2)).length} offer a knock or gin',
    )
    ..writeln(
      'model wins: against careful ${wins['careful']}/${games['careful']}, '
      'against patient ${wins['patient']}/${games['patient']}',
    );
}

/// [_player], keeping the outcome of each of its decisions.
final class _Recording implements Player {
  _Recording(this._player);

  final Player _player;
  final outcomes = <DecisionOutcome>[];

  @override
  String get name => _player.name;

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    final d = await _player.decide(view, legal);
    outcomes.add(DecisionOutcome.of(d));
    return d;
  }
}

const _rules = {'yes': true, 'no': false};

const _devices = {'cpu': false, 'gpu': true};

Map<String, String> _parse(List<String> args) {
  const known = {'model', 'count', 'seed', 'rules', 'out', 'device'};
  final opts = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (!a.startsWith('--') || !known.contains(a.substring(2))) {
      throw FormatException('unknown argument "$a"');
    }
    if (i + 1 >= args.length) throw FormatException('missing value for $a');
    opts[a.substring(2)] = args[++i];
  }
  return opts;
}
