import 'dart:isolate';
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';

/// The engine's [TeacherPlayer], thinking in a background isolate so the
/// screen does not freeze while it plays out its deals.
///
/// Decides exactly as `TeacherPlayer(seed: seed, ...).decideNow` does, `meta`
/// included. Without [seed], each instance takes a random one.
final class BackgroundTeacher implements Player {
  BackgroundTeacher({int? seed, this.deals = 160, this.margin = 2})
    : seed = seed ?? Random().nextInt(1 << 31);

  final int seed;
  final int deals;
  final double margin;

  @override
  String get name => 'teacher';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    if (legal.length == 1) return Decision(legal.single);
    final (seed, deals, margin) = (this.seed, this.deals, this.margin);
    return Isolate.run(
      () => TeacherPlayer(
        seed: seed,
        deals: deals,
        margin: margin,
      ).decideNow(view, legal),
    );
  }
}

/// The Teacher behind the debug setting that shows the Teacher's values of
/// your moves: margin 2, a random seed and [deals] as chosen in the settings.
/// Never the Teacher you play against.
Player overlayTeacher(int deals) => BackgroundTeacher(deals: deals);
