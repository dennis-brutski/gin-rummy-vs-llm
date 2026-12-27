// Stands in for the program that engine/bin/house/build.sh builds, in tests:
// `pretended_bridge.dart LOG ANSWER MODELS STRENGTH SEED`.
//
// Reads a request per line and answers with ANSWER, or with a move of its own
// if that is empty; `exit` ends it with a complaint. In a file in the folder
// LOG, named by its process id, it writes its other arguments, all it reads and
// `ended`.
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

/// The cards in the order of his numbers.
final _cards = [
  for (final suit in ['♠', '♥', '♦', '♣'])
    for (final rank in 'A 2 3 4 5 6 7 8 9 10 J Q K'.split(' '))
      Card.parse('$rank$suit'),
];

Future<void> main(List<String> args) async {
  final [folder, answer, ...rest] = args;
  final log = File('$folder/$pid');
  void write(String line) =>
      log.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);

  write(jsonEncode(rest));
  final lines = stdin.transform(utf8.decoder).transform(const LineSplitter());
  await for (final line in lines) {
    write(line);
    if (answer == 'exit') {
      stderr.writeln('belief net');
      await stderr.flush();
      exit(101);
    }
    final view = (jsonDecode(line) as Map)['view'] as Map<String, Object?>;
    stdout.writeln(answer.isEmpty ? jsonEncode(_move(view)) : answer);
  }
  write('ended');
}

/// Passes, draws from the stock, knocks as soon as it may and otherwise throws
/// the card that leaves the least deadwood.
Map<String, Object?> _move(Map<String, Object?> view) {
  if (view['phase'] == 'first') return {'t': 'pass'};
  if (view['phase'] != 'disc') return {'t': 'stock'};
  final hand = (view['hand']! as List).cast<int>();
  int left(int thrown) => bestMelds([
    for (final id in hand)
      if (id != thrown) _cards[id],
  ]).deadwoodPoints;
  final best = [
    for (final id in hand)
      if (id != view['taken']) id,
  ].reduce((a, b) => left(b) < left(a) ? b : a);
  return {'t': 'disc', 'c': best, 'knock': left(best) <= 10};
}
