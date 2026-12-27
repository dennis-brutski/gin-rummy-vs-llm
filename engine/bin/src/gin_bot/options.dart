import 'dart:io';

import 'levels.dart';

/// What gin-bot prints when it can't make sense of its arguments.
const ginBotUsage =
    'usage: gin-bot match --vs OPPONENT [--level 1|2|3] [--games N] '
    '[--seed N] [--jobs N] [--record FILE] [--files FOLDER]\n'
    '       gin-bot play [--level 1|2|3] [--seed N] [--files FOLDER]\n'
    'OPPONENT: level1, level2, level3, house, house:grandmaster or a command; '
    'N games: an even number';

/// The level with the number [text], 3 by default; null if there is none.
Level? levelOf(String? text) => Level.values
    .where((level) => '${level.number}' == (text ?? '3'))
    .firstOrNull;

/// Where the networks and the native library are if nobody says so: the
/// program's own folder.
String get ownFolder {
  const isCompiled = bool.fromEnvironment('dart.vm.product');
  final program = isCompiled
      ? Platform.resolvedExecutable
      : Platform.script.toFilePath();
  return File(program).parent.path;
}
