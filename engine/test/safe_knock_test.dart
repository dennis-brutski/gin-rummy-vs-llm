import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

void main() {
  test(
    'at 98-80 it knocks in some positions, only where the Teacher discards',
    () {
      final file = File('../train/train-500k-part5.jsonl');
      if (!file.existsSync()) return markTestSkipped('no part 5 here');
      var safe = 0;
      var checked = 0;
      for (final text in file.readAsLinesSync().take(3000)) {
        final line = jsonDecode(text) as Map<String, Object?>;
        final ids = (line['legal']! as List).cast<String>();
        if (!ids.any((a) => a.startsWith('knock'))) continue;
        final turn = line['turn']! as int;
        final s = stateFromPositionLine({
          ...line,
          'scores': turn == 0 ? [98, 80] : [80, 98],
        });
        final view = viewFor(s, s.turn);
        final legal = [for (final id in ids) actionFromId(id)];
        final plain = TeacherPlayer(seed: s.seed).decideNow(view, legal);
        final knocking = (botByName(
          'teacher+safeknock',
          s.seed,
        ) as TeacherPlayer).decideNow(view, legal);
        if (knocking.meta['safe_knock'] == true) {
          expect(plain.action, isA<Discard>());
          expect(knocking.action, anyOf(isA<Knock>(), isA<Gin>()));
          safe++;
        } else {
          expect(knocking.action, plain.action);
        }
        if (++checked == 40) break;
      }
      expect(checked, 40);
      expect(safe, greaterThan(0));
    },
  );
}
