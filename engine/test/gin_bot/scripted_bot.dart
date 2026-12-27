// A bot for the tests of gin-bot: `scripted_bot.dart MODE [LOG [MOVES]]`.
//
// It plays the first legal move for MOVES moves (default 0) and then does what
// MODE says. With LOG, a folder, it writes all it reads to a file there, named
// by its process id.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final mode = args[0];
  final log = args.length > 1 ? File('${args[1]}/$pid') : null;
  final before = args.length > 2 ? int.parse(args[2]) : 0;
  log?.writeAsStringSync('');
  // Goes on when its input ends: only killing it helps.
  if (mode == 'silent') Timer.periodic(const Duration(seconds: 1), (_) {});

  var moves = 0;
  final lines = stdin.transform(utf8.decoder).transform(const LineSplitter());
  await for (final line in lines) {
    log?.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
    final message = jsonDecode(line) as Map<String, Object?>;
    if (message['type'] != 'move') continue;
    final first = jsonEncode({'move': (message['legal']! as List).first});
    if (moves++ < before) {
      stdout.writeln(first);
      continue;
    }
    switch (mode) {
      case 'first':
        stdout.writeln(first);
      case 'twice':
        stdout.write('$first\n$first\n');
      case 'illegal':
        stdout.writeln('{"move":"discard everything"}');
      case 'garbage':
        stdout.writeln('I would knock');
      case 'silent':
        break;
      case 'exit':
        stderr.writeln('out of ideas');
        await stderr.flush();
        exit(3);
      default:
        throw ArgumentError.value(mode, 'mode');
    }
  }
}
