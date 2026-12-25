// Records every decision of games that the search plays against itself, for
// train/net/learn_from_search.py. train/learn_round.py runs it.
//
//   search_games NET GUESSER GAMES FIRST_SEED JOBS OUT_PREFIX
//
// See src/record_games.dart for the environment and the format of the files.
import 'dart:io';

import 'src/search_games_command.dart';

Future<void> main(List<String> args) async {
  final code = await searchGamesCommand(
    args,
    stdout,
    stderr,
    Platform.environment,
  );
  await stdout.flush();
  // Not just exitCode: after an error other isolates may still play.
  exit(code);
}
