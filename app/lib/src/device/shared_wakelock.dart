import 'dart:io';

import 'device_services.dart';

/// [DeviceServices] whose wakelock is shared by several holders (an open
/// game, running downloads): each `keepAwake(true)` takes a hold, each
/// `keepAwake(false)` gives one back, and the screen may sleep only when no
/// hold is left.
class SharedWakelock implements DeviceServices {
  SharedWakelock(this._device);

  final DeviceServices _device;
  int _holds = 0;

  @override
  Future<Directory> documents() => _device.documents();

  @override
  Future<void> keepAwake(bool on) async {
    if (on) {
      _holds++;
      if (_holds == 1) await _device.keepAwake(true);
    } else if (_holds > 0) {
      _holds--;
      if (_holds == 0) await _device.keepAwake(false);
    }
  }

  @override
  Future<void> share(File f) => _device.share(f);
}
