// Plays a local GGUF model against a bot, logs every decision, and prints the
// model's wins with a 95% Wilson interval (a game with a fallback move never
// counts as a win), points per game, gin and undercut shares, hands won, and its
// seconds per decision.
//
// Hands won is a second measure next to games won: the model's share of the
// hands someone won, with a 95% Wilson interval, drawn hands left out. Games
// with a fallback count as they are. Hands in the same game are not
// independent, so the hands interval is a little too narrow.
//
//   dart run bin/match.dart --model hf://unsloth/Qwen3-0.6B-GGUF/Qwen3-0.6B-Q4_K_M.gguf
//       --vs careful --mode json_action --rules yes --games 20 --seed 1
//       --out decisions.jsonl
//
// --device gpu runs the model on a GPU backend (Vulkan): faster, but GPU
// arithmetic can differ slightly from the CPU's, so a rare move may differ from
// the phone's. Use it for speed (game tests, value lost), not exact replays.
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:gin_llm_llamadart/gin_llm_llamadart.dart';
import 'package:llamadart/llamadart.dart' show LlamaUnsupportedException;

const _usage =
    'usage: dart run bin/match.dart --model <path|url|hf://owner/repo/file.gguf> '
    '[--vs <bot>] [--mode json_action|json_reason|score] [--rules yes|no] '
    '[--games N] [--seed S] [--out decisions.jsonl] [--device cpu|gpu]';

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
  final withRules = _rules[opts['rules'] ?? 'yes'];
  final device = opts['device'] ?? 'cpu';
  final gpu = _devices[device];
  final games = int.tryParse(opts['games'] ?? '20');
  final seed = int.tryParse(opts['seed'] ?? '1');
  final outPath = opts['out'] ?? 'decisions.jsonl';
  if (modelUri == null ||
      mode == null ||
      withRules == null ||
      gpu == null ||
      games == null ||
      games < 1 ||
      seed == null) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }
  // A wrong bot name stops here, before the model is loaded.
  try {
    botByName(vs, 0);
  } on ArgumentError catch (e) {
    stderr
      ..writeln('--vs "$vs": ${e.message}')
      ..writeln(_usage);
    exitCode = 64;
    return;
  }

  stdout.writeln('loading $modelUri on $device (the first run downloads it)');
  final LlamadartClient client;
  try {
    client = await LlamadartClient.load(modelUri, gpu: gpu);
  } on LlamaUnsupportedException catch (e) {
    stderr.writeln(e.message);
    exitCode = 1;
    return;
  }
  stdout.writeln('backend: ${client.backend}');
  final out = File(outPath).openWrite();
  final outcomes = <DecisionOutcome>[];
  final records = <GameRecord>[];
  var wins = 0;
  var gamesWithFallback = 0;
  try {
    for (var g = 0; g < games; g++) {
      final gameSeed = seed + g;
      // Seats alternate: on odd games the model sits in seat 1.
      final llmSeat = g.isOdd ? 1 : 0;
      final llm = LlmPlayer(
        client: client,
        mode: mode,
        gameSeed: gameSeed,
        withRules: withRules,
      );
      final bot = botByName(vs, gameSeed * 2);
      final players = llmSeat == 0 ? [llm, bot] : [bot, llm];
      final types = [
        for (var s = 0; s < 2; s++) s == llmSeat ? 'local_llm' : 'bot',
      ];
      final log = DecisionLog(
        write: out.writeln,
        now: DateTime.now,
        gameId: '${client.model}-$vs-${mode.wire}-s$gameSeed',
        device: device,
      );
      final gameOutcomes = <DecisionOutcome>[];
      final record = await playGame(
        players,
        gameSeed,
        onDecision: (before, seat, legal, d) {
          log.onDecision(before, seat, legal, d);
          if (seat == llmSeat) gameOutcomes.add(DecisionOutcome.of(d));
        },
      );
      log.onGameEnd(record, types);
      await out.flush();
      records.add(record);
      outcomes.addAll(gameOutcomes);
      final hadFallback = gameOutcomes.any((o) => o.fallback);
      if (hadFallback) gamesWithFallback++;
      final won = countsAsWin(record, llmSeat, gameOutcomes);
      if (won) wins++;
      stdout.writeln(
        'game ${g + 1}/$games seed $gameSeed: '
        '${won
            ? 'model won'
            : record.winner == llmSeat
            ? 'model won with a fallback, not counted'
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
  final stats = MoveStats(outcomes);
  // evaluate tells the sides apart by name; fixed labels keep them apart even
  // if the model shares a name with the bot.
  final (a: model, b: bot) = evaluate(
    const ['model', 'bot'],
    [
      for (final (g, r) in records.indexed)
        GameRecord(
          seed: r.seed,
          players: g.isOdd ? const ['bot', 'model'] : const ['model', 'bot'],
          winner: r.winner,
          finalScores: r.finalScores,
          hands: r.hands,
          handResults: r.handResults,
        ),
    ],
  ).pairs.single;
  stdout
    ..writeln(
      '${client.model} on $device (${mode.wire}, prompt '
      '${promptVersionFor(withRules: withRules)}) vs $vs: wins $wins/$games  '
      '${_pct(wins / games)}% [${_pct(w.lo)}–${_pct(w.hi)}]',
    )
    ..writeln(
      'points per game: model ${model.averagePoints.round()}, '
      '$vs ${bot.averagePoints.round()}  '
      'gin ${_pct(model.ginShare)}%  undercut ${_pct(model.undercutShare)}%',
    )
    ..writeln(
      'hands: model won ${model.handWins} of '
      '${model.hands - model.drawnHands} decided  '
      '${_pct(model.handWinRate)}% '
      '[${_pct(model.handInterval.lo)}–${_pct(model.handInterval.hi)}]  '
      'drawn ${model.drawnHands}',
    )
    ..writeln(
      'decisions ${stats.moves}  fallbacks ${stats.fallbacks}  '
      'games with a fallback, never counted as wins: $gamesWithFallback',
    )
    ..writeln(
      'seconds per decision: mean ${_secs(stats.meanSeconds)}  '
      'p95 ${_secs(stats.p95Seconds)}',
    )
    ..writeln('log: $outPath');
}

final _modes = {for (final m in AnswerMode.values) m.wire: m};

const _rules = {'yes': true, 'no': false};

const _devices = {'cpu': false, 'gpu': true};

String _pct(double x) => (x * 100).toStringAsFixed(1);

String _secs(double x) => x.toStringAsFixed(2);

Map<String, String> _parse(List<String> args) {
  const known = {
    'model',
    'vs',
    'mode',
    'rules',
    'games',
    'seed',
    'out',
    'device',
  };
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
