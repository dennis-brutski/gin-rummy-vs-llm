import 'package:gin_app/src/game/pacing.dart';

/// No waits and no thinking ticks: bots move as soon as they have decided, so
/// tests play without pumping fake time and leave no timer behind.
class InstantPacing implements Pacing {
  const InstantPacing();

  @override
  void Function() after(Duration d, void Function() done) {
    done();
    return () {};
  }

  @override
  void Function() every(Duration period, void Function() tick) => () {};
}

/// Waits and ticks that end only when the test says so.
class SteppedPacing implements Pacing {
  final _waits = <({Duration d, void Function() done})>[];
  final _tickers = <void Function()>[];

  /// The waits not yet ended, oldest first.
  List<Duration> get waits => [for (final w in _waits) w.d];

  /// The periods of the tickers still running.
  final periods = <Duration>[];

  @override
  void Function() after(Duration d, void Function() done) {
    final w = (d: d, done: done);
    _waits.add(w);
    return () => _waits.remove(w);
  }

  @override
  void Function() every(Duration period, void Function() tick) {
    _tickers.add(tick);
    periods.add(period);
    return () {
      final i = _tickers.indexOf(tick);
      if (i < 0) return;
      _tickers.removeAt(i);
      periods.removeAt(i);
    };
  }

  /// Ends the oldest wait.
  void next() => _waits.removeAt(0).done();

  /// One tick of every ticker running.
  void tick() {
    for (final t in [..._tickers]) {
      t();
    }
  }
}
