// The match command of llm_llamadart's bin/match.dart.
import 'package:gin_engine/cli.dart';
import 'package:gin_engine/gin_engine.dart';

import '../client.dart';
import '../llm_player.dart';
import '../move_stats.dart';
import '../prompt.dart';
import 'local_model.dart';
import 'model_game.dart';

const _usage =
    'usage: dart run bin/match.dart --model <path|url|hf://owner/repo/file.gguf> '
    '[--vs <bot>] [--mode json_action|json_reason|score] [--rules yes|no] '
    '[--games N] [--seed S] [--out decisions.jsonl] [--device cpu|gpu]';

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; opens the model with [open]. Returns the exit code.
Future<int> matchCommand(
  List<String> args,
  StringSink out,
  StringSink err,
  OpenModel open,
) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {
      'model',
      'vs',
      'mode',
      'rules',
      'games',
      'seed',
      'out',
      'device',
    });
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(_usage);
    return 64;
  }
  final modelUri = opts['model'];
  final vs = opts['vs'] ?? 'greedy';
  final mode = _modes[opts['mode'] ?? AnswerMode.jsonAction.wire];
  final withRules = rulesValues[opts['rules'] ?? 'yes'];
  final device = opts['device'] ?? 'cpu';
  final games = int.tryParse(opts['games'] ?? '20');
  final seed = int.tryParse(opts['seed'] ?? '1');
  final outPath = opts['out'] ?? 'decisions.jsonl';
  if (modelUri == null ||
      mode == null ||
      withRules == null ||
      !deviceValues.containsKey(device) ||
      games == null ||
      games < 1 ||
      seed == null) {
    err.writeln(_usage);
    return 64;
  }
  // A wrong bot name stops here, before the model is loaded.
  try {
    botByName(vs, 0);
  } on ArgumentError catch (e) {
    err
      ..writeln('--vs "$vs": ${e.message}')
      ..writeln(_usage);
    return 64;
  }

  return withModel(
    modelUri,
    (client) => _play(
      client,
      vs: vs,
      mode: mode,
      withRules: withRules,
      schedule: alternatingGames(seed, games),
      device: device,
      outPath: outPath,
      out: out,
    ),
    open: open,
    device: device,
    out: out,
    err: err,
  );
}

Future<int> _play(
  LlmClient client, {
  required String vs,
  required AnswerMode mode,
  required bool withRules,
  required List<SeriesGame> schedule,
  required String device,
  required String outPath,
  required StringSink out,
}) async {
  final games = schedule.length;
  final outcomes = <DecisionOutcome>[];
  final played = <SeriesRecord>[];
  var gamesWithFallback = 0;
  await withOutput(outPath, (log) async {
    for (final (g, game) in schedule.indexed) {
      final (played: result, outcomes: bySide) = await playModelGame(
        game,
        a: (gameSeed) => LlmPlayer(
          client: client,
          mode: mode,
          gameSeed: gameSeed,
          withRules: withRules,
        ),
        b: (gameSeed) => botByName(vs, gameSeed * 2),
        models: const {Side.a},
        log: log,
        gameId: '${client.model}-$vs-${mode.wire}-s${game.seed}',
        device: device,
      );
      played.add(result);
      outcomes.addAll(bySide[Side.a]!);
      if (bySide[Side.a]!.any((o) => o.fallback)) gamesWithFallback++;
      final ending = switch (result.winner) {
        Side.a when result.countedWinner == null =>
          'model won with a fallback, not counted',
        Side.a => 'model won',
        Side.b => '$vs won',
        null => 'no winner',
      };
      out.writeln(
        'game ${g + 1}/$games seed ${game.seed}: $ending '
        '${result.pointsOf(Side.a)}–${result.pointsOf(Side.b)}',
      );
    }
  });

  final stats = MoveStats(outcomes);
  final model = SideResult('model', Side.a, played);
  final bot = SideResult(vs, Side.b, played);
  out
    ..writeln(
      '${client.model} on $device (${mode.wire}, prompt '
      '${promptVersionFor(withRules: withRules)}) vs $vs: wins ${model.wins}/$games  '
      '${_pct(model.winRate)}% [${_pct(model.interval.lo)}–${_pct(model.interval.hi)}]',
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
  return 0;
}

final _modes = {for (final m in AnswerMode.values) m.wire: m};

String _pct(double x) => (x * 100).toStringAsFixed(1);

String _secs(double x) => x.toStringAsFixed(2);
