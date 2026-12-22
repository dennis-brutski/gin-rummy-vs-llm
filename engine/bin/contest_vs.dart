// A bot of the EAAI 2021 gin rummy contest against one of ours, or two of
// either kind. Each result is printed as its game ends.
//
//   bash tool/contest/build.sh ~/git/ginrummy /tmp/contest
//   dart run bin/contest_vs.dart /tmp/contest contest:MARJJ_v5 greedy GAMES SEED JOBS
import 'dart:io';

import 'src/contest_vs_command.dart';

Future<void> main(List<String> args) async {
  exitCode = await contestVsCommand(args, stdout, stderr);
}
