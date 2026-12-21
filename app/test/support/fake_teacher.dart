import 'dart:async';

import 'package:gin_app/src/models/teacher_values.dart';
import 'package:gin_engine/gin_engine.dart';

/// A Teacher that answers each question with [valueOf] and [bestOf] as
/// soon as it is asked, or, when [hold] is set, only once the test completes
/// the question's [Completer] in [held]. Logs every question and the deals it
/// was made with.
class FakeTeacher {
  FakeTeacher({this.hold = false});

  final bool hold;
  final made = <int>[];
  final asked = <({PlayerView view, List<Action> legal, int deals})>[];
  final held = <Completer<Decision>>[];

  /// The value of the [i]th legal action: −2.0, −0.5, +1.0, …
  static double valueOf(int i) => -2 + 1.5 * i;

  /// The Teacher's move: a knock when there is one, else the last action.
  static Action bestOf(List<Action> legal) =>
      legal.whereType<Knock>().firstOrNull ?? legal.last;

  static Decision answer(List<Action> legal) => Decision(
    bestOf(legal),
    meta: {
      'values': {for (final (i, a) in legal.indexed) a.id: valueOf(i)},
    },
  );

  /// The chip text of [a] for [legal].
  static String textOf(List<Action> legal, Action a) =>
      teacherValueText(valueOf(legal.indexWhere((l) => l.id == a.id)));

  Player call(int deals) {
    made.add(deals);
    return _FakeTeacherPlayer(this, deals);
  }
}

class _FakeTeacherPlayer implements Player {
  _FakeTeacherPlayer(this.fake, this.deals);

  final FakeTeacher fake;
  final int deals;

  @override
  String get name => 'teacher';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) {
    fake.asked.add((view: view, legal: legal, deals: deals));
    if (!fake.hold) return Future.value(FakeTeacher.answer(legal));
    final c = Completer<Decision>();
    fake.held.add(c);
    return c.future;
  }
}
