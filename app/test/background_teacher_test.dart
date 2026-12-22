import 'dart:async';
import 'dart:collection';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/background_teacher.dart';
import 'package:gin_engine/gin_engine.dart';

/// Legal actions that send a message to [_port] whenever one is read, also from
/// another isolate: the Teacher reads them for every deal.
class _WatchedActions extends ListBase<Action> {
  _WatchedActions(this._actions, this._port);

  final List<Action> _actions;
  final SendPort _port;

  @override
  int get length => _actions.length;

  @override
  set length(int _) => throw UnsupportedError('read-only');

  @override
  Action operator [](int i) {
    _port.send(null);
    return _actions[i];
  }

  @override
  void operator []=(int _, Action _) => throw UnsupportedError('read-only');
}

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

  group('stopped', () {
    const farTooMany = 1 << 40;
    const soon = Duration(seconds: 10);
    final s = newGame(4);
    final view = viewFor(s, s.turn);
    final legal = legalActions(s);

    test('in the middle of its deals, its isolate ends', () async {
      var reads = 0;
      final working = Completer<void>();
      final port = ReceivePort();
      addTearDown(port.close);
      port.listen((_) {
        if (++reads == 100) working.complete();
      });
      final t = BackgroundTeacher(seed: 11, deals: farTooMany);
      addTearDown(t.stop);
      unawaited(t.decide(view, _WatchedActions(legal, port.sendPort)));
      await working.future;

      await t.stop().timeout(soon);
      await pumpEventQueue();
      final readsWhenStopped = reads;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(reads, readsWhenStopped);
    });

    test('before its isolate has started, it ends too, without an answer or '
        'an error', () async {
      final t = BackgroundTeacher(seed: 11, deals: farTooMany);
      var ended = false;
      // An error would fail the test as unhandled.
      unawaited(t.decide(view, legal).whenComplete(() => ended = true));
      await t.stop().timeout(soon);
      await pumpEventQueue();
      expect(ended, isFalse);
    });

    test('it ends every question it has, and answers a new one asked at once',
        () async {
      final t = BackgroundTeacher(seed: 11, deals: 20);
      var answers = 0;
      for (var i = 0; i < 2; i++) {
        unawaited(t.decide(view, legal).then((_) => answers++));
      }
      final stopped = t.stop();
      final d = await t.decide(view, legal).timeout(soon);
      await stopped.timeout(soon);
      await pumpEventQueue();
      expect(answers, 0);
      final expected = TeacherPlayer(
        seed: 11,
        deals: 20,
      ).decideNow(view, legal);
      expect(d.action, expected.action);
      expect(d.meta, expected.meta);
    });

    test('with nothing to work out, it does nothing', () async {
      final t = BackgroundTeacher(seed: 11, deals: 20);
      await t.stop().timeout(soon);
      await t.decide(view, legal).timeout(soon);
      await t.stop().timeout(soon);
      expect((await t.decide(view, legal).timeout(soon)).meta['deals'], 20);
    });
  });

  test('a failure in its isolate comes to whoever asked', () async {
    final s = newGame(4);
    await expectLater(
      // There is nothing to choose from.
      BackgroundTeacher(seed: 1, deals: 20).decide(viewFor(s, s.turn), []),
      throwsStateError,
    );
  });
}
