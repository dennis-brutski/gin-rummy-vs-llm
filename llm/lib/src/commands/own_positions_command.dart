// The own_positions command of llm_llamadart's bin/own_positions.dart.
import 'package:gin_engine/cli.dart';
import 'package:gin_engine/gin_engine.dart';

import '../client.dart';
import '../llm_player.dart';
import '../move_stats.dart';
import '../prompt.dart';
import 'local_model.dart';

const _usage =
    'usage: dart run bin/own_positions.dart '
    '--model <path|url|hf://owner/repo/file.gguf> --count N --seed S '
    '[--rules no|yes] --out positions.jsonl [--device cpu|gpu]';

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; opens the model with [open]. Returns the exit code.
Future<int> ownPositionsCommand(
  List<String> args,
  StringSink out,
  StringSink err,
  OpenModel open,
) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {
      'model',
      'count',
      'seed',
      'rules',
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
  final count = int.tryParse(opts['count'] ?? '');
  final seed = int.tryParse(opts['seed'] ?? '');
  final withRules = rulesValues[opts['rules'] ?? 'no'];
  final device = opts['device'] ?? 'cpu';
  final outPath = opts['out'];
  if (modelUri == null ||
      count == null ||
      count < 1 ||
      seed == null ||
      seed < 0 ||
      withRules == null ||
      !deviceValues.containsKey(device) ||
      outPath == null) {
    err.writeln(_usage);
    return 64;
  }
  // A seed kept for evaluation stops here, before the model is loaded.
  try {
    checkTrainingSeed(seed);
  } on ArgumentError catch (e) {
    err.writeln('${e.message}. No file written.');
    return 1;
  }

  return withModel(
    modelUri,
    (client) => _play(
      client,
      count: count,
      seed: seed,
      withRules: withRules,
      outPath: outPath,
      err: err,
    ),
    open: open,
    device: device,
    out: err,
    err: err,
  );
}

Future<int> _play(
  LlmClient client, {
  required int count,
  required int seed,
  required bool withRules,
  required String outPath,
  required StringSink err,
}) async {
  final candidates = <(GameState, List<Action>)>[];
  var kept = <(GameState, List<Action>)>[];
  final wins = {'careful': 0, 'patient': 0};
  final games = {'careful': 0, 'patient': 0};
  var played = 0;
  final watch = Stopwatch()..start();
  final complete = await withOutput(outPath, (file) async {
    for (var gameSeed = seed; kept.length < count; gameSeed++) {
      try {
        checkTrainingSeed(gameSeed);
      } on ArgumentError catch (e) {
        err.writeln(
          '${e.message}. Not $count positions from games below it, '
          'only ${kept.length}, in $outPath.',
        );
        return false;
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
        file.writeln(positionJson(s, legal));
      }
      await file.flush();
      err.writeln(
        'game $played seed $gameSeed: $result  '
        '${kept.length}/$count positions, '
        '${kept.where((p) => offersKnockOrGin(p.$2)).length} knock or gin  '
        '${(watch.elapsed.inSeconds / 60).toStringAsFixed(1)} min',
      );
    }
    return true;
  });
  if (!complete) return 1;

  err
    ..writeln(
      '$played games played, ${kept.length} positions, '
      '${kept.where((p) => offersKnockOrGin(p.$2)).length} offer a knock or gin',
    )
    ..writeln(
      'model wins: against careful ${wins['careful']}/${games['careful']}, '
      'against patient ${wins['patient']}/${games['patient']}',
    );
  return 0;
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
