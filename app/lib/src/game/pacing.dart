import 'dart:async';

/// How a game waits: between bot moves, and while a bot thinks.
abstract interface class Pacing {
  /// Calls [done] once [d] has passed, unless the returned function is called
  /// first.
  void Function() after(Duration d, void Function() done);

  /// Calls [tick] every [period] until the returned function is called.
  void Function() every(Duration period, void Function() tick);
}

/// The app's pacing: real timers.
class TimedPacing implements Pacing {
  const TimedPacing();

  @override
  void Function() after(Duration d, void Function() done) =>
      Timer(d, done).cancel;

  @override
  void Function() every(Duration period, void Function() tick) =>
      Timer.periodic(period, (_) => tick()).cancel;
}
