// The h2h command of llm_llamadart's bin/h2h.dart.
import 'package:gin_engine/gin_engine.dart';

import '../client.dart';
import '../llm_player.dart';
import '../prompt.dart';
import 'local_model.dart';
import 'model_game.dart';

const _usage =
    'usage: dart run bin/h2h.dart A.gguf B.gguf SEED|S1,S2,… GAMES OUT.jsonl';

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; opens the models with [open]. Returns the exit code.
Future<int> h2hCommand(
  List<String> args,
  StringSink out,
  StringSink err,
  OpenModel open,
) async {
  final listed = args.length == 5
      ? args[2].split(',').map(int.tryParse).toList()
      : const <int?>[null];
  final games = args.length == 5 ? int.tryParse(args[3]) ?? 0 : 0;
  if (listed.contains(null) ||
      games < 1 ||
      (listed.length > 1 && listed.length != games)) {
    err.writeln(_usage);
    return 64;
  }
  final paths = [args[0], args[1]];
  final seeds = listed.length > 1
      ? listed.cast<int>()
      : [for (var g = 0; g < games; g++) listed.single! + g];
  return withModels(
    paths,
    (clients) => _play(paths, clients, seeds, args[4], out),
    open: open,
    gpu: true,
    out: out,
    err: err,
  );
}

Future<int> _play(
  List<String> paths,
  List<LlmClient> clients,
  List<int> seeds,
  String logPath,
  StringSink out,
) async {
  final labels = {
    for (final side in Side.values)
      side: paths[side.index].split('/').last.split('-').first,
  };
  Player Function(int) model(Side side) =>
      (gameSeed) => LlmPlayer(
        client: clients[side.index],
        mode: AnswerMode.score,
        gameSeed: gameSeed,
        withRules: false,
      );
  final played = <SeriesRecord>[];
  final fallbackGames = {for (final side in Side.values) side: 0};
  // The counted winner of each seed's games: A in seat 0, then B in seat 0.
  final winners = <int, List<Side?>>{};
  await withOutput(logPath, (log) async {
    for (final (i, game) in bothSeatsGames(seeds).indexed) {
      final round = i ~/ seeds.length;
      final [first, second] = [
        for (var seat = 0; seat < 2; seat++) labels[game.sideAt(seat)]!,
      ];
      final (played: result, :outcomes) = await playModelGame(
        game,
        a: model(Side.a),
        b: model(Side.b),
        models: const {Side.a, Side.b},
        log: log,
        gameId: '$first-vs-$second-s${game.seed}',
        device: 'gpu',
      );
      played.add(result);
      for (final side in Side.values) {
        if (outcomes[side]!.any((o) => o.fallback)) {
          fallbackGames[side] = fallbackGames[side]! + 1;
        }
      }
      (winners[game.seed] ??= [null, null])[round] = result.countedWinner;
      final winner = result.winner;
      final [s0, s1] = result.record.finalScores;
      out.writeln(
        'round ${round + 1} seed ${game.seed}: $first (seat 0) '
        '$s0 – $s1 $second (seat 1)  '
        'winner ${winner == null ? 'none' : labels[winner]}'
        '${winner == result.countedWinner ? '' : ' with a fallback, not counted'}',
      );
    }
  });

  final a = SideResult(labels[Side.a]!, Side.a, played);
  final b = SideResult(labels[Side.b]!, Side.b, played);
  int sweeps(Side side) =>
      winners.values.where((w) => w.every((x) => x == side)).length;
  final split = winners.values.where((w) => w[0] != w[1]).length;
  out
    ..writeln(
      'games won: ${a.player} ${a.wins}, ${b.player} ${b.wins} of ${a.games}',
    )
    ..writeln(
      'points per game: ${a.player} ${a.averagePoints.round()}, '
      '${b.player} ${b.averagePoints.round()}',
    )
    ..writeln(
      'seeds won both seats: ${a.player} ${sweeps(Side.a)}, '
      '${b.player} ${sweeps(Side.b)}, split $split',
    )
    ..writeln(
      'games with a fallback: ${a.player} ${fallbackGames[Side.a]}, '
      '${b.player} ${fallbackGames[Side.b]}',
    );
  return 0;
}
