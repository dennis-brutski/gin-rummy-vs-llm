import 'dart:io';

import '../models/model_catalog.dart';
import 'device_services.dart';

/// `added_models.json` in [DeviceServices.documents].
class DocumentsAddedModelsFile implements AddedModelsFile {
  DocumentsAddedModelsFile(this._device);

  static const name = 'added_models.json';

  final DeviceServices _device;

  Future<File> _file() async =>
      File('${(await _device.documents()).path}/$name');

  @override
  Future<String?> read() async {
    final f = await _file();
    return f.existsSync() ? f.readAsStringSync() : null;
  }

  /// Writes a temporary file and renames it, so a crash midway leaves the
  /// old list whole. The file is small: read and written synchronously.
  @override
  Future<void> write(String json) async {
    final f = await _file();
    File('${f.path}.tmp')
      ..writeAsStringSync(json, flush: true)
      ..renameSync(f.path);
  }
}
