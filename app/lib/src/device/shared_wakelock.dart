import 'device_services.dart';

/// A [Wakelock] shared by several holders (an open game, running downloads):
/// each `keepAwake(true)` takes a hold, each `keepAwake(false)` gives one
/// back, and the screen may sleep only when no hold is left.
class SharedWakelock implements Wakelock {
  SharedWakelock(this._wakelock);

  final Wakelock _wakelock;
  int _holds = 0;

  @override
  Future<void> keepAwake(bool on) async {
    if (on) {
      _holds++;
      if (_holds == 1) await _wakelock.keepAwake(true);
    } else if (_holds > 0) {
      _holds--;
      if (_holds == 0) await _wakelock.keepAwake(false);
    }
  }
}
