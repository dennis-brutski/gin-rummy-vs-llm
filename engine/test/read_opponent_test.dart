import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

import '../bin/src/read_opponent_command.dart';
import '../bin/src/worksheet_hand.dart';
import 'look_ahead/net_files.dart';
import 'look_ahead/nets.dart';

void main() {
  final temp = Directory.systemTemp.createTempSync('read_opponent');
  tearDownAll(() => temp.deleteSync(recursive: true));

  final net = writeJsonNet(
    '${temp.path}/guesser.json',
    randomNet(dealInputs, dealOutputs, 3),
  );

  /// The lines of both seats of the first three hands of a game, with a sheet
  /// at every throw, and the true hands of the opponent at each.
  final lines = <String>[];
  final truth = <List<String>>[];
  var s = newGame(7000003);
  for (var n = 0; n < 3; n++) {
    final hands = [for (var seat = 0; seat < 2; seat++) WorksheetHand(s, seat)];
    final held = [<List<String>>[], <List<String>>[]];
    while (!s.isHandOver) {
      final legal = legalActions(s);
      // Takes every other card on offer, so that there are clues.
      final take = s.history.length % 4 < 2;
      final move = legal.firstWhere(
        (a) => switch (a) {
          TakeUpcard() || TakeDiscard() => take,
          PassUpcard() || DrawStock() => !take,
          _ => true,
        },
        orElse: () => legal.first,
      );
      JudgedMoves? all;
      if (s.phase == Phase.discard) {
        all = (
          moves: legal,
          chances: [for (final _ in legal) .5],
          forecasts: [for (final _ in legal) (won: 50, gain: 9, loss: 9)],
        );
        held[s.turn].add(
          [for (final card in s.hands[1 - s.turn]) cardCode(card)]..sort(),
        );
      }
      final after = apply(s, move);
      for (final hand in hands) {
        hand.add(s, move, after, sheet: all, judge: n == 1 ? all : null);
      }
      s = after;
    }
    lines.addAll(hands.map((hand) => jsonEncode(hand.toJson())));
    truth.addAll(held.expand((of) => of));
    if (s.phase == Phase.handOver) s = nextHand(s);
  }

  Future<(int, String)> run(List<String> lines, String out, [int jobs = 1]) {
    File('${temp.path}/in.jsonl').writeAsStringSync(lines.join('\n'));
    final errors = StringBuffer();
    return readOpponentCommand(
      [net, '${temp.path}/in.jsonl', '${temp.path}/$out', '$jobs'],
      StringBuffer(),
      errors,
    ).then((code) => (code, '$errors'));
  }

  test('every sheet gets the true cards, a line for each card thrown, and '
      'the rest stays', () async {
    expect(await run(lines, 'one.jsonl'), (0, ''));
    expect(await run(lines, 'three.jsonl', 3), (0, ''));
    final text = File('${temp.path}/one.jsonl').readAsStringSync();
    expect(File('${temp.path}/three.jsonl').readAsStringSync(), text);

    final read = [
      for (final line in const LineSplitter().convert(text))
        jsonDecode(line) as Map<String, Object?>,
    ];
    final sheets = [
      for (final hand in read)
        for (final step in hand['steps']! as List)
          if ((step as Map)['sheet'] case final Map<String, Object?> sheet)
            sheet,
    ];
    expect(sheets.length, greaterThan(10));
    final clues = <Object?>{};
    final hands = <String>[];
    for (final sheet in sheets) {
      final really = sheet.remove('really')! as Map;
      hands.add(([...really['hand'] as List]..sort()).join(' '));
      expect(sheet.remove('ready'), inInclusiveRange(0, 100));
      final judge = sheet['judge'] as Map<String, Object?>?;
      for (final of in [sheet, ?judge]) {
        final opponent = of.remove('opponent')! as List;
        final thrown = {
          for (final move in of['moves']! as List) (move as List).last,
        };
        expect([for (final line in opponent) (line as List).first], thrown);
        for (final line in opponent) {
          expect(int.parse((line as List).last as String), lessThan(101));
          clues.add(line[1]);
        }
        expect(thrown, containsAll(really['uses'] as List));
      }
    }
    expect(clues, {'took', 'threw', 'refused', 'none'});
    expect(hands..sort(), [for (final hand in truth) hand.join(' ')]..sort());
    expect(read.map(jsonEncode), lines);
  });

  test('a card that was not dealt stops the run and names the line', () async {
    final wrong = lines[1].replaceFirst(RegExp(r'"up","\w\w"'), '"up","Xx"');
    final (code, error) = await run([lines[0], wrong], 'wrong.jsonl');
    expect(code, 1);
    expect(error, contains('in.jsonl line 2: '));
    expect(File('${temp.path}/wrong.jsonl').existsSync(), isFalse);
  });
}
