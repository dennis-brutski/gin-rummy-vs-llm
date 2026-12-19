// Two local GGUF models head to head on the GPU (score mode, no rules): GAMES
// seeds from SEED (or the GAMES seeds of a comma list) with A in seat 0, then the same seeds with B in seat 0. Logs
// every decision and prints games won, points per game and, seed by seed,
// which model won in both seats.
//
//   dart run bin/h2h.dart A.gguf B.gguf SEED GAMES OUT.jsonl
//   dart run bin/h2h.dart A.gguf B.gguf 9400006,9400010 2 OUT.jsonl
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:gin_llm_llamadart/gin_llm_llamadart.dart';

Future<void> main(List<String> args) async {
  final listed = args.length == 5
      ? args[2].split(',').map(int.tryParse).toList()
      : const <int?>[null];
  final games = args.length == 5 ? int.tryParse(args[3]) ?? 0 : 0;
  if (listed.contains(null) ||
      games < 1 ||
      (listed.length > 1 && listed.length != games)) {
    stderr.writeln(
      'usage: dart run bin/h2h.dart A.gguf B.gguf SEED|S1,S2,… GAMES OUT.jsonl',
    );
    exitCode = 64;
    return;
  }
  final names = [args[0], args[1]];
  final seeds = listed.length > 1
      ? listed.cast<int>()
      : [for (var g = 0; g < games; g++) listed.single! + g];
  final out = File(args[4]).openWrite();
  final clients = [
    for (final n in names) await LlamadartClient.load(n, gpu: true),
  ];
  final labels = [for (final n in names) n.split('/').last.split('-').first];
  stdout.writeln('backend: ${clients.map((c) => c.backend).join(', ')}');
  final wins = [0, 0], points = [0, 0], fallbacks = [0, 0];
  // round 0: A in seat 0; round 1: B in seat 0, same seeds.
  final perSeed = <int, List<int?>>{};
  for (var round = 0; round < 2; round++) {
    for (var g = 0; g < games; g++) {
      final s = seeds[g];
      final order = round == 0 ? [0, 1] : [1, 0]; // seat -> model index
      final players = [
        for (final m in order)
          LlmPlayer(
            client: clients[m],
            mode: AnswerMode.score,
            gameSeed: s,
            withRules: false,
          ),
      ];
      final log = DecisionLog(
        write: out.writeln,
        now: DateTime.now,
        gameId: '${labels[order[0]]}-vs-${labels[order[1]]}-s$s',
        device: 'gpu',
      );
      final fb = [false, false];
      final r = await playGame(
        players,
        s,
        onDecision: (before, seat, legal, d) {
          log.onDecision(before, seat, legal, d);
          if (DecisionOutcome.of(d).fallback) fb[seat] = true;
        },
      );
      log.onGameEnd(r, const ['local_llm', 'local_llm']);
      await out.flush();
      for (var seat = 0; seat < 2; seat++) {
        points[order[seat]] += r.finalScores[seat];
        if (fb[seat]) fallbacks[order[seat]]++;
      }
      final winner = r.winner == null ? null : order[r.winner!];
      if (winner != null) wins[winner]++;
      (perSeed[s] ??= [null, null])[round] = winner;
      stdout.writeln(
        'round ${round + 1} seed $s: ${labels[order[0]]} (seat 0) '
        '${r.finalScores[0]} – ${r.finalScores[1]} ${labels[order[1]]} (seat 1)  '
        'winner ${winner == null ? 'none' : labels[winner]}',
      );
    }
  }
  await out.close();
  for (final c in clients) {
    await c.dispose();
  }
  var sweepA = 0, sweepB = 0, split = 0;
  for (final w in perSeed.values) {
    if (w[0] == 0 && w[1] == 0) sweepA++;
    if (w[0] == 1 && w[1] == 1) sweepB++;
    if (w[0] != w[1]) split++;
  }
  stdout
    ..writeln(
      'games won: ${labels[0]} ${wins[0]}, ${labels[1]} ${wins[1]} of ${2 * games}',
    )
    ..writeln(
      'points per game: ${labels[0]} ${(points[0] / (2 * games)).round()}, '
      '${labels[1]} ${(points[1] / (2 * games)).round()}',
    )
    ..writeln(
      'seeds won both seats: ${labels[0]} $sweepA, ${labels[1]} $sweepB, split $split',
    )
    ..writeln(
      'games with a fallback: ${labels[0]} ${fallbacks[0]}, ${labels[1]} ${fallbacks[1]}',
    );
}
