// Our bot for other programs: `match` lets it play against another level or
// any other bot and counts the wins, `play` answers positions with moves.
//
//   dart run bin/gin_bot.dart match --vs "python3 bin/example_bot.py"
//       --level 1 --games 100 --files ../app/assets/net
//   dart run bin/gin_bot.dart play --level 1 --files ../app/assets/net
//
// Levels 2 and 3 also need libfastnet.so in the folder of --files: see
// bin/native/playout.rs.
//
// For `--vs house`, Gin Against the House, see bin/house/README.md.
import 'dart:io';

import 'src/gin_bot/match_command.dart';
import 'src/gin_bot/options.dart';
import 'src/gin_bot/play_command.dart';

Future<void> main(List<String> args) async {
  exitCode = await ginBotCommand(args, stdin, stdout, stderr);
}

/// Runs gin-bot with [args], writing normal output to [out] and errors to
/// [err]; returns the exit code. Only `play` reads [input].
Future<int> ginBotCommand(
  List<String> args,
  Stream<List<int>> input,
  StringSink out,
  StringSink err,
) async {
  switch (args) {
    case ['match', ...final rest]:
      return matchCommand(rest, out, err);
    case ['play', ...final rest]:
      return playCommand(rest, input, out, err);
    default:
      err.writeln(ginBotUsage);
      return 64;
  }
}
