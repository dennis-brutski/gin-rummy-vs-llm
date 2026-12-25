import 'dart:math';

import 'view.dart';
import 'win_chances.dart';

/// The chance of the player of [view] to win the game, in the steps of
/// [WinChances], after a hand that brings it these [points]: negative if the
/// opponent wins the hand, 0 for a draw. By [table], or else Careful's.
int winStepsAfter(int points, PlayerView view, [WinChances? table]) {
  // Seat 1 deals hand 1, and the deal alternates.
  final nextDealer = view.handNo.isOdd ? 0 : 1;
  return (table ?? WinChances.careful).steps(
    mine: view.scores[view.seat] + max(points, 0),
    theirs: view.scores[1 - view.seat] + max(-points, 0),
    dealing: view.seat == nextDealer,
  );
}

/// The standard error of the average of [results] minus [baseResults], two
/// moves' results on the same deals.
double errorOfDifference(List<int> results, List<int> baseResults) {
  final n = results.length;
  var sum = 0;
  var squares = 0;
  for (var i = 0; i < n; i++) {
    final difference = results[i] - baseResults[i];
    sum += difference;
    squares += difference * difference;
  }
  // Whole numbers up to here, so equal differences give exactly 0.
  return sqrt((n * squares - sum * sum) / (n - 1)) / n;
}
