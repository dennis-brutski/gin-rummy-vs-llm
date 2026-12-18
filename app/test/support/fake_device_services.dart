import 'dart:io';

import 'package:gin_app/src/device/device_services.dart';

/// [DeviceServices] over a temporary documents folder; records wakelock
/// calls and shared files.
class FakeDeviceServices implements DeviceServices {
  FakeDeviceServices() : dir = Directory.systemTemp.createTempSync('gin_app_');

  /// The documents folder.
  final Directory dir;

  /// Every [keepAwake] argument, in order.
  final List<bool> awake = [];

  /// Every shared file, in order.
  final List<File> shared = [];

  /// The files of every share, one list per share, in order.
  final List<List<File>> shares = [];

  /// Whether the screen is kept awake now.
  bool get isAwake => awake.isNotEmpty && awake.last;

  @override
  Future<Directory> documents() async => dir;

  @override
  Future<void> keepAwake(bool on) async => awake.add(on);

  @override
  Future<void> share(List<File> files) async {
    shares.add(files);
    shared.addAll(files);
  }

  /// Deletes the documents folder.
  void dispose() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}
