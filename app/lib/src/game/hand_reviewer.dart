import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gin_engine/gin_engine.dart';

import '../models/participant.dart';
import 'game_steps.dart';
import 'game_store.dart';
import 'review_store.dart';

/// Answers tasks away from the screen's isolate.
abstract interface class ReviewRun {
  /// The answer to each of [tasks], in their order; null once it was closed.
  /// Asked again only after the answers. Fails if the work does; after that,
  /// only [close] may be called.
  Future<List<ReviewAnswer>?> answers(List<ReviewTask> tasks);
  Future<void> close();
}

/// Names a hand: its game's seed and its number.
typedef _HandId = (int seed, int handNo);

/// A hand that waits for its review.
class _Waiting {
  _Waiting(this.game, this.handNo, {required this.tips});

  final SavedGame game;
  final int handNo;
  final bool tips;

  _HandId get id => (game.seed, handNo);

  /// Throws an [ArgumentError] when the hand does not replay or is not over.
  late final HandToReview work = HandToReview.fromGame(
    game.seed,
    game.actions,
    handNo: handNo,
    seat: game.players.indexOf(Participant.human.id),
  );

  /// The answers to the first tasks of [work].
  final answers = <ReviewAnswer>[];

  /// The share of the tasks that is done. Without an answer, it does not look
  /// at [work], which may fail.
  double get progress =>
      answers.isEmpty ? 0 : answers.length / work.tasks.length;
}

/// Reviews finished hands in the background, the newest first, a few tasks at a
/// time, and keeps the reviews in a [ReviewStore]. Between the tasks it waits
/// while somebody holds it. Tells its listeners when a review is there or its
/// progress changes.
class HandReviewer extends ChangeNotifier {
  /// [newRun] starts the isolates that work, [batch] tasks at a time. They end
  /// when nothing waits.
  HandReviewer({
    required this._store,
    required this._newRun,
    required this._batch,
  }) {
    _loading = _load();
  }

  final ReviewStore _store;
  final ReviewRun Function() _newRun;
  final int _batch;

  late final Future<void> _loading;
  final _reviews = <_HandId, StoredReview>{};

  /// The newest last.
  final _waiting = <_HandId, _Waiting>{};
  final _holders = <Object>{};
  ReviewRun? _run;
  bool _working = false;
  bool _disposed = false;

  Future<void> _load() async {
    try {
      for (final r in await _store.load()) {
        _reviews[(r.seed, r.handNo)] = r;
      }
    } on Object catch (e) {
      debugPrint('Reviews not loaded: $e');
    }
    if (_disposed) return;
    _waiting.removeWhere((id, _) => _reviews.containsKey(id));
    notifyListeners();
  }

  /// Reviews hand [handNo] of [game]; [tips] when a bot's moves were shown in
  /// it. Ignored if it is reviewed or waits, or if nobody in [game] is human.
  void add(SavedGame game, {required int handNo, bool tips = false}) {
    if (_disposed || !game.players.contains(Participant.human.id)) return;
    final hand = _Waiting(game, handNo, tips: tips);
    if (_reviews.containsKey(hand.id) || _waiting.containsKey(hand.id)) return;
    _waiting[hand.id] = hand;
    notifyListeners();
    unawaited(_work());
  }

  /// Reviews every finished hand of [game] that has no review.
  void addGame(SavedGame game) {
    if (!game.players.contains(Participant.human.id)) return;
    final steps = replaySteps(game.seed, game.actions);
    if (steps == null) return;
    for (final hand in replayHands(steps)) {
      if (hand.result != null) add(game, handNo: hand.number);
    }
  }

  HandReview? reviewOf(int seed, int handNo) =>
      _reviews[(seed, handNo)]?.review;

  /// The reviews of the game with [seed], by hand.
  List<StoredReview> reviewsOf(int seed) => [
    for (final r in _reviews.values)
      if (r.seed == seed) r,
  ]..sort((a, b) => a.handNo.compareTo(b.handNo));

  /// Whether a bot's moves were shown in that hand; false when it has no
  /// review.
  bool tipsShown(int seed, int handNo) =>
      _reviews[(seed, handNo)]?.tips ?? false;

  /// How much of the review is done, 0 to 1; null when that hand does not wait
  /// for one.
  double? progressOf(int seed, int handNo) =>
      _waiting[(seed, handNo)]?.progress;

  /// No new tasks until every holder let go. Holding twice is holding once.
  void hold(Object by) => _holders.add(by);

  void release(Object by) {
    if (_holders.remove(by) && _holders.isEmpty) unawaited(_work());
  }

  /// Works until nothing waits or somebody holds it.
  Future<void> _work() async {
    if (_working) return;
    _working = true;
    await _loading;
    while (!_disposed && _holders.isEmpty && _waiting.isNotEmpty) {
      if (!await _nextTasks(_waiting.values.last)) break;
    }
    _working = false;
    if (_waiting.isEmpty) _closeRun();
  }

  /// The next tasks of [hand]. False when the run was closed meanwhile: then
  /// the hand waits for the next [add] or [release].
  Future<bool> _nextTasks(_Waiting hand) async {
    final HandReview review;
    try {
      final tasks = hand.work.tasks;
      final next = tasks.skip(hand.answers.length).take(_batch).toList();
      final answers = await (_run ??= _newRun()).answers(next);
      if (_disposed) return false;
      if (answers == null) {
        _run = null;
        return false;
      }
      hand.answers.addAll(answers);
      if (hand.answers.length < tasks.length) {
        notifyListeners();
        return true;
      }
      review = HandReview.of(hand.work, hand.answers);
    } on Object catch (e) {
      if (_disposed) return false;
      debugPrint('Hand ${hand.handNo} not reviewed: $e');
      _waiting.remove(hand.id);
      _closeRun();
      notifyListeners();
      return true;
    }
    final stored = (
      seed: hand.game.seed,
      handNo: hand.handNo,
      tips: hand.tips,
      review: review,
    );
    _waiting.remove(hand.id);
    _reviews[hand.id] = stored;
    notifyListeners();
    try {
      await _store.add(stored);
    } on Object catch (e) {
      debugPrint('Review not saved: $e');
    }
    return true;
  }

  void _closeRun() {
    final run = _run;
    _run = null;
    if (run != null) unawaited(run.close());
  }

  @override
  void dispose() {
    _disposed = true;
    _closeRun();
    super.dispose();
  }
}
