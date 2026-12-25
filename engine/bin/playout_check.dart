// Checks the playouts on the graphics card (NET_DEVICE=cuda) against those on
// the processor. The environment is that of search_games.dart.
//
//   playout_check same NET [SECONDS]
//   playout_check speed NET GUESSER [SECONDS] [JOBS]
//
// same: the share of playouts with the same moves; fails below 99.5%.
// speed: records the same games both ways, each for SECONDS (60).
import 'dart:io';

import 'src/playout_check_command.dart';

Future<void> main(List<String> args) async {
  final code = await playoutCheckCommand(
    args,
    stdout,
    stderr,
    Platform.environment,
  );
  await stdout.flush();
  exit(code);
}
