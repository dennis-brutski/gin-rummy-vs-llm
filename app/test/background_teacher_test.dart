import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/background_teacher.dart';
import 'package:gin_engine/gin_engine.dart';

void main() {
  test('decides as TeacherPlayer does, meta included', () async {
    final s = newGame(4);
    final view = viewFor(s, s.turn);
    final legal = legalActions(s);
    expect(legal.length, greaterThan(1));

    final d = await BackgroundTeacher(seed: 11, deals: 20).decide(view, legal);
    final expected = TeacherPlayer(seed: 11, deals: 20).decideNow(view, legal);
    expect(d.action, expected.action);
    expect(d.meta, expected.meta);
    expect(d.meta['deals'], 20);
  });

  test('the defaults are 160 deals and a margin of 2', () {
    final t = BackgroundTeacher();
    expect((t.deals, t.margin), (160, 2));
    expect(t.name, 'teacher');
  });

  test('a single legal action is the answer', () async {
    final s = newGame(4);
    const only = PassUpcard();
    final d = await BackgroundTeacher(seed: 1)
        .decide(viewFor(s, s.turn), [only]);
    expect(d.action, only);
  });

  for (final deals in [160, 640]) {
    test("the overlay's Teacher plays $deals deals with a margin of 2", () {
      final t = overlayTeacher(deals);
      expect(t, isA<BackgroundTeacher>());
      final teacher = t as BackgroundTeacher;
      expect((teacher.deals, teacher.margin), (deals, 2));
    });
  }
}
