// Plays games of two bots and prints every position with at least two legal
// actions as a position line, `by` naming the bot to move.
//
//   dart run bin/guess_games.dart <bot> <bot> <first seed> <games>
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

Future<void> main(List<String> args) async {
  final first = int.parse(args[2]);
  for (var seed = first; seed < first + int.parse(args[3]); seed++) {
    final players = [for (final name in args.take(2)) botByName(name, seed)];
    final seats = seed.isOdd ? players.reversed.toList() : players;
    await playGame(
      seats,
      seed,
      onDecision: (s, seat, legal, _) {
        if (legal.length < 2) return;
        final line = jsonDecode(positionJson(s, legal)) as Map;
        stdout.writeln(jsonEncode({...line, 'by': seats[seat].name}));
      },
    );
  }
}
