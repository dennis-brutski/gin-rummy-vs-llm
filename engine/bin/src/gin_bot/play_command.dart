import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/cli.dart';
import 'package:gin_engine/gin_engine.dart';

import 'levels.dart';
import 'messages.dart';
import 'options.dart';

/// `gin-bot play`: our bot answers the move messages on [input], for a program
/// that plays the game.
Future<int> playCommand(
  List<String> args,
  Stream<List<int>> input,
  StringSink out,
  StringSink err,
) async {
  int usage([String? why]) {
    if (why != null) err.writeln(why);
    err.writeln(ginBotUsage);
    return 64;
  }

  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {'level', 'seed', 'files'});
  } on FormatException catch (e) {
    return usage(e.message);
  }
  final level = levelOf(opts['level']);
  final seed = int.tryParse(opts['seed'] ?? '1');
  if (level == null || seed == null) return usage();

  final Player bot;
  try {
    bot = ContestRules(
      levelPlayer(level, BotFiles(opts['files'] ?? ownFolder), seed: seed),
    );
  } on FileSystemException catch (e) {
    err.writeln('${e.message}: ${e.path}');
    return 1;
  } on ArgumentError catch (e) {
    // A network or a library that does not load.
    err.writeln(e);
    return 1;
  }

  // `bind`, because `transform` fails for a stream of a subtype of List<int>.
  final lines = const Utf8Decoder(allowMalformed: true)
      .bind(input)
      .transform(const LineSplitter());
  await for (final line in lines) {
    Map<String, Object?>? answer;
    try {
      answer = await _answer(bot, line);
    } on FormatException catch (e) {
      answer = {'error': e.message};
      // A position that can't be, such as one with a card twice, may fail
      // anywhere in the bot. The next line can still be answered.
      // ignore: avoid_catches_without_on_clauses
    } catch (e) {
      answer = {'error': 'not a position to play: $e'};
    }
    if (answer != null) out.writeln(jsonEncode(answer));
  }
  return 0;
}

/// The answer to [line]; null if it needs none.
Future<Map<String, Object?>?> _answer(Player bot, String line) async {
  final message = jsonDecode(line);
  if (message is! Map<String, Object?>) {
    throw const FormatException('not a JSON object');
  }
  if (message['type'] == 'handOver') return null;
  final (:view, :legal) = readMoveMessage(message);
  return {'move': (await bot.decide(view, legal)).action.id};
}
