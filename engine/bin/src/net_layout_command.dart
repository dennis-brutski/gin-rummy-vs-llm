// The net_layout command of bin/net_layout.dart.
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

const _usage = 'usage: dart run bin/net_layout.dart layout.json';

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; returns the exit code.
Future<int> netLayoutCommand(
  List<String> args,
  StringSink out,
  StringSink err,
) async {
  if (args.length != 1) {
    err.writeln(_usage);
    return 64;
  }
  await File(args.single).writeAsString(netLayoutJson());
  return 0;
}
