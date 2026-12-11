// Plays a local GGUF model against a bot, logs every decision, and prints the
// model's wins with a 95% Wilson interval and its seconds per decision.
//
//   dart run bin/match.dart --model hf://unsloth/Qwen3-0.6B-GGUF/Qwen3-0.6B-Q4_K_M.gguf
//       --vs greedy --mode json_action --games 20 --seed 1 --out decisions.jsonl
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:gin_llm_llamadart/gin_llm_llamadart.dart';

const _usage =
    'usage: dart run bin/match.dart --model <path|url|hf://owner/repo/file.gguf> '
    '[--vs greedy|random] [--mode json_action|json_reason|score] '
    '[--games N] [--seed S] [--out decisions.jsonl]';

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
  final vs = opts['vs'] ?? 'greedy';
  final mode = _modes[opts['mode'] ?? AnswerMode.jsonAction.wire];
  final games = int.tryParse(opts['games'] ?? '20');
  final seed = int.tryParse(opts['seed'] ?? '1');
  final outPath = opts['out'] ?? 'decisions.jsonl';
  if (modelUri == null ||
      !const {'greedy', 'random'}.contains(vs) ||
      mode == null ||
      games == null ||
      games < 1 ||
      seed == null) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }

  stdout.writeln('loading $modelUri (the first run downloads it)');
  final client = await LlamadartClient.load(modelUri);
  final out = File(outPath).openWrite();
  final latencies = <double>[];
  var wins = 0;
  var fallbacks = 0;
  try {
    for (var g = 0; g < games; g++) {
      final gameSeed = seed + g;
      // Seats alternate: on odd games the model sits in seat 1.
      final llmSeat = g.isOdd ? 1 : 0;
      final llm = LlmPlayer(client: client, mode: mode, gameSeed: gameSeed);
      final bot = vs == 'greedy' ? GreedyPlayer() : RandomPlayer(gameSeed * 2);
      final players = llmSeat == 0 ? [llm, bot] : [bot, llm];
      final types = [
        for (var s = 0; s < 2; s++) s == llmSeat ? 'local_llm' : 'bot',
      ];
      final log = DecisionLog(
        write: out.writeln,
        now: DateTime.now,
        gameId: '${client.model}-$vs-${mode.wire}-s$gameSeed',
      );
      final record = await playGame(
        players,
        gameSeed,
        onDecision: (before, seat, legal, d) {
          log.onDecision(before, seat, legal, d);
          if (seat != llmSeat) return;
          final latency = d.meta['latency_ms'];
          if (latency is Map && latency['total'] is int) {
            latencies.add((latency['total'] as int) / 1000);
          }
          if (d.meta['fallback'] == true) fallbacks++;
        },
      );
      log.onGameEnd(record, types);
      await out.flush();
      final won = record.winner == llmSeat;
      if (won) wins++;
      stdout.writeln(
        'game ${g + 1}/$games seed $gameSeed: '
        '${won
            ? 'model won'
            : record.winner == null
            ? 'no winner'
            : '$vs won'} '
        '${record.finalScores[llmSeat]}–${record.finalScores[1 - llmSeat]}',
      );
    }
  } finally {
    await out.close();
    await client.dispose();
  }

  final w = wilson(wins, games);
  stdout
    ..writeln(
      '${client.model} (${mode.wire}) vs $vs: wins $wins/$games  '
      '${_pct(wins / games)}% [${_pct(w.lo)}–${_pct(w.hi)}]',
    )
    ..writeln(
      'decisions ${latencies.length}  fallbacks $fallbacks  '
      'seconds per decision: mean ${_secs(_mean(latencies))}  '
      'p95 ${_secs(_p95(latencies))}',
    )
    ..writeln('log: $outPath');
}

final _modes = {for (final m in AnswerMode.values) m.wire: m};

String _pct(double x) => (x * 100).toStringAsFixed(1);

String _secs(double x) => x.toStringAsFixed(2);

double _mean(List<double> xs) =>
    xs.isEmpty ? 0 : xs.reduce((a, b) => a + b) / xs.length;

/// The nearest-rank 95th percentile.
double _p95(List<double> xs) {
  if (xs.isEmpty) return 0;
  final sorted = [...xs]..sort();
  final rank = (0.95 * sorted.length).ceil();
  return sorted[rank - 1];
}

Map<String, String> _parse(List<String> args) {
  const known = {'model', 'vs', 'mode', 'games', 'seed', 'out'};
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
