import 'dart:async';

import 'package:gin_app/src/game/hand_reviewer.dart';
import 'package:gin_app/src/game/review_store.dart';
import 'package:gin_engine/gin_engine.dart';

/// A [ReviewRun] that answers when the test says so. Like the real one it
/// answers null once it was closed.
class FakeReviewRun implements ReviewRun {
  /// The batches asked for, oldest first.
  final asked =
      <({List<ReviewTask> tasks, Completer<List<ReviewAnswer>?> answer})>[];

  bool closed = false;

  @override
  Future<List<ReviewAnswer>?> answers(List<ReviewTask> tasks) {
    final answer = Completer<List<ReviewAnswer>?>();
    asked.add((tasks: tasks, answer: answer));
    if (closed) answer.complete(null);
    return answer.future;
  }

  @override
  Future<void> close() async {
    closed = true;
    for (final (tasks: _, :answer) in asked) {
      if (!answer.isCompleted) answer.complete(null);
    }
  }

  /// Answers the last batch: no costly move, [luck] for each task.
  void answer({double luck = 0}) {
    final (:tasks, :answer) = asked.last;
    answer.complete([for (final _ in tasks) (costly: null, luck: luck)]);
  }

  /// Fails the last batch.
  void fail() => asked.last.answer.completeError(StateError('no networks'));
}

/// A [HandReviewer] over [runs], to which it adds each run it starts.
HandReviewer fakeReviewer({
  ReviewStore? store,
  List<FakeReviewRun>? runs,
  int batch = 1000,
}) => HandReviewer(
  store: store ?? MemoryReviewStore(),
  newRun: () {
    final run = FakeReviewRun();
    runs?.add(run);
    return run;
  },
  batch: batch,
);

/// A review with these numbers; each of [costly] is a move's place, what was
/// played, what was better, and their chances.
HandReview reviewWith({
  double before = 0.5,
  double after = 0.5,
  double cards = 0,
  List<(int, String, String, double, double)> costly = const [],
}) => HandReview.fromJson({
  'version': handReviewVersion,
  'before': before,
  'after': after,
  'cards': cards,
  'costly': [
    for (final (move, played, better, chancePlayed, chanceBetter) in costly)
      {
        'move': move,
        'played': played,
        'better': better,
        'chancePlayed': chancePlayed,
        'chanceBetter': chanceBetter,
      },
  ],
});
