// The small network against a bot, one game per isolate, each result printed
// as its game ends. The network sits in seat 0 on even games.
//
//   dart run bin/net_vs.dart weights.json teacher:640 GAMES SEED
import 'dart:io';

import 'src/net_vs_command.dart';

Future<void> main(List<String> args) async {
  exitCode = await netVsCommand(args, stdout, stderr);
}
