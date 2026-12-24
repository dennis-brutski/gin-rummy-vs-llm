// Rebuilds the games search_vs wrote (env RECORD) from seed and moves: every move must be legal, and winner and score the same.
// game_replay_check FILE
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

void main(List<String> args) {
  var games = 0, moves = 0;
  final valued = <String, int>{};
  for (final line in File(args.single).readAsLinesSync()) {
    final g = jsonDecode(line) as Map<String, dynamic>;
    var s = newGame(g['seed'] as int);
    for (final [id as String, values as List] in (g['moves'] as List).cast<List<dynamic>>()) {
      if (s.phase == Phase.handOver) s = nextHand(s);
      final action = actionFromId(id), legal = legalActions(s);
      if (!isLegal(s, action)) throw StateError('game ${g['game']}: $id is not legal');
      for (final [move, win, ...] in values.cast<List<dynamic>>()) {
        if (!legal.any((a) => a.id == move) || (win as num) < 0 || win > 1) throw StateError('game ${g['game']}: value $win for $move');
      }
      final player = (g['players'] as List)[s.turn] as String;
      if (values.isNotEmpty) valued[player] = (valued[player] ?? 0) + 1;
      s = apply(s, action);
      moves++;
    }
    final same = s.phase == Phase.gameOver ? s.lastHand!.winner == g['winner'] && '${s.finalScores}' == '${g['final']}' : g['winner'] == null;
    if (!same) throw StateError('game ${g['game']} ends differently: ${s.finalScores} for ${g['final']}');
    games++;
  }
  print('$games games rebuilt, $moves moves; with values: $valued');
}
