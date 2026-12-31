import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/hand_reviewer.dart';
import 'package:gin_app/src/game/review_store.dart';

import 'support/fake_review_run.dart';
import 'support/positions.dart';

/// [at] as a saved game of you against a bot.
SavedGame _game(
  Position at, {
  List<String> players = const ['human', 'level1'],
}) => SavedGame(seed: at.seed, players: players, actions: at.actions);

/// A store that cannot be read or written.
class _BrokenStore implements ReviewStore {
  @override
  Future<List<StoredReview>> load() async => throw StateError('disk');
  @override
  Future<void> add(StoredReview r) async => throw StateError('disk');
}

void main() {
  final seed = greedyGame.seed;
  final game = _game(greedyGame);

  late MemoryReviewStore store;
  late List<FakeReviewRun> runs;
  late List<String> printed;
  setUp(() {
    store = MemoryReviewStore();
    runs = [];
    printed = [];
    final before = debugPrint;
    debugPrint = (text, {wrapWidth}) => printed.add(text!);
    addTearDown(() => debugPrint = before);
  });

  HandReviewer reviewer({int batch = 1000, ReviewStore? over}) {
    final r = fakeReviewer(store: over ?? store, runs: runs, batch: batch);
    addTearDown(r.dispose);
    return r;
  }

  test('a hand is reviewed, stored and told to listeners', () async {
    final r = reviewer(batch: 4);
    final progress = <double?>[];
    r.addListener(() => progress.add(r.progressOf(seed, 1)));
    r.add(game, handNo: 1, tips: true);
    expect(progress, [0]);
    expect(r.reviewOf(seed, 1), isNull);
    await pumpEventQueue();
    while (r.progressOf(seed, 1) != null) {
      expect(runs.single.asked.last.tasks.length, lessThanOrEqualTo(4));
      runs.single.answer(luck: 0.01);
      await pumpEventQueue();
    }
    final tasks = runs.single.asked.fold(0, (sum, a) => sum + a.tasks.length);
    expect(r.reviewOf(seed, 1)!.cards, closeTo(tasks * 0.01, 1e-9));
    expect(r.tipsShown(seed, 1), isTrue);
    expect(progress.last, isNull);
    final done = [for (final p in progress.take(progress.length - 1)) p!];
    expect(done.length, greaterThan(2));
    expect(done, [...done]..sort());
    expect(done.last, lessThan(1));
    final [kept] = await store.load();
    expect((kept.seed, kept.handNo, kept.tips), (seed, 1, true));
    // Nothing waits any more.
    expect(runs.single.closed, isTrue);
    expect(printed, isEmpty);
  });

  test('held, it asks for nothing new and keeps the answers it has', () async {
    final r = reviewer(batch: 3)..add(game, handNo: 1);
    await pumpEventQueue();
    r.hold('bot');
    runs.single.answer();
    await pumpEventQueue();
    expect(runs.single.asked, hasLength(1));
    final progress = r.progressOf(seed, 1)!;
    expect(progress, greaterThan(0));

    r.release('bot');
    await pumpEventQueue();
    final [first, second] = runs.single.asked;
    expect(second.tasks.first, isNot(same(first.tasks.first)));
    expect(r.progressOf(seed, 1), progress);
  });

  test('it goes on only when every holder has let go', () async {
    final r = reviewer()
      ..hold('bot')
      ..hold('bot')
      ..hold('table')
      ..add(game, handNo: 1);
    await pumpEventQueue();
    expect(runs, isEmpty);
    r.release('bot');
    await pumpEventQueue();
    expect(runs, isEmpty);
    r.release('table');
    await pumpEventQueue();
    expect(runs.single.asked, hasLength(1));
  });

  test('the newest hand comes first', () async {
    final r = reviewer(batch: 3)..add(game, handNo: 1);
    await pumpEventQueue();
    r.add(game, handNo: 2);
    runs.single.answer();
    await pumpEventQueue();
    final kept = r.progressOf(seed, 1)!;
    while (r.reviewOf(seed, 2) == null) {
      runs.single.answer();
      await pumpEventQueue();
      expect(r.progressOf(seed, 1), kept);
    }
    runs.single.answer();
    await pumpEventQueue();
    expect(r.progressOf(seed, 1), greaterThan(kept));
  });

  test('a hand that fails has no review, and the next one goes on', () async {
    final r = reviewer()
      ..add(game, handNo: 1)
      ..add(game, handNo: 2);
    await pumpEventQueue();
    runs.single.fail();
    await pumpEventQueue();
    expect(r.reviewOf(seed, 2), isNull);
    expect(r.progressOf(seed, 2), isNull);
    expect(printed, hasLength(1));
    // The run that failed is not asked again.
    expect(runs.first.closed, isTrue);
    runs.last.answer();
    await pumpEventQueue();
    expect(r.reviewOf(seed, 1), isNotNull);
  });

  test('a hand that does not replay is dropped', () async {
    final r = reviewer()
      ..add(_game(greedyFirstHand.back(1)), handNo: 1)
      ..addGame(SavedGame(seed: 1, players: ['human'], actions: ['no move']));
    await pumpEventQueue();
    expect(r.progressOf(greedyFirstHand.seed, 1), isNull);
    expect(printed, hasLength(1));
  });

  test('a run that was closed is no failure: the hand waits on', () async {
    final r = reviewer(batch: 3)..add(game, handNo: 1);
    await pumpEventQueue();
    runs.single.answer();
    await pumpEventQueue();
    final kept = r.progressOf(seed, 1)!;
    await runs.single.close();
    await pumpEventQueue();
    expect(r.progressOf(seed, 1), kept);
    expect(printed, isEmpty);

    r
      ..hold('bot')
      ..release('bot');
    await pumpEventQueue();
    expect(runs, hasLength(2));
    runs.last.answer();
    await pumpEventQueue();
    expect(r.progressOf(seed, 1), greaterThan(kept));
  });

  test(
    'a match without a human and a hand already reviewed are ignored',
    () async {
      final before = reviewer()..add(game, handNo: 1);
      await pumpEventQueue();
      runs.single.answer();
      await pumpEventQueue();
      before.add(game, handNo: 1);
      expect(before.progressOf(seed, 1), isNull);

      runs.clear();
      final r = reviewer()
        ..add(game, handNo: 1)
        ..add(_game(greedyGame, players: ['level1', 'level2']), handNo: 2)
        ..addGame(_game(greedyGame, players: ['level1', 'level2']));
      await pumpEventQueue();
      expect(r.reviewOf(seed, 1), isNotNull);
      expect(r.progressOf(seed, 1), isNull);
      expect(r.progressOf(seed, 2), isNull);
      expect(runs, isEmpty);
    },
  );

  test('addGame reviews only the hands that have none', () async {
    final r = reviewer()..add(game, handNo: 2);
    await pumpEventQueue();
    runs.single.answer();
    await pumpEventQueue();
    // The last hand is not over.
    r.addGame(_game(greedyGame.back(1)));
    expect(
      [for (var hand = 1; hand <= 4; hand++) r.progressOf(seed, hand)],
      [0, null, 0, null],
    );
  });

  test('closed during a review, it reviews the hand when the game is added '
      'again', () async {
    final closed = fakeReviewer(store: store, runs: runs, batch: 3)
      ..add(game, handNo: 1);
    await pumpEventQueue();
    closed.dispose();
    await pumpEventQueue();
    expect(runs.single.closed, isTrue);
    expect(await store.load(), isEmpty);
    expect(printed, isEmpty);

    runs.clear();
    final r = reviewer()..addGame(_game(greedyFirstHand));
    await pumpEventQueue();
    runs.single.answer();
    await pumpEventQueue();
    expect(r.reviewOf(seed, 1), isNotNull);
  });

  test('a store that fails stops no review', () async {
    final r = reviewer(over: _BrokenStore())..add(game, handNo: 1);
    await pumpEventQueue();
    runs.single.answer();
    await pumpEventQueue();
    expect(r.reviewOf(seed, 1), isNotNull);
    expect(printed, hasLength(2));
  });
}
