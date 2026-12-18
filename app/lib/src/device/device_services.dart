import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// What keeps the phone's screen on.
abstract interface class Wakelock {
  /// Keeps the screen on while [on].
  Future<void> keepAwake(bool on);
}

/// What the app needs from the phone besides models.
abstract interface class DeviceServices implements Wakelock {
  /// The app documents folder (settings, saved games, decision log).
  Future<Directory> documents();

  /// Opens one share sheet for all of [files].
  Future<void> share(List<File> files);
}

/// The real phone: `path_provider`, `wakelock_plus`, `share_plus`.
class PlatformDeviceServices implements DeviceServices {
  @override
  Future<Directory> documents() => getApplicationDocumentsDirectory();

  @override
  Future<void> keepAwake(bool on) => WakelockPlus.toggle(enable: on);

  @override
  Future<void> share(List<File> files) async {
    await SharePlus.instance.share(
      ShareParams(files: [for (final f in files) XFile(f.path)]),
    );
  }
}
