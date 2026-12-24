import 'dart:io';

import 'package:gin_llm/gin_llm.dart';
import 'package:path_provider/path_provider.dart';

import '../models/model_catalog.dart';

/// `models` in the app's external files folder, where adb can put files
/// without root (`/sdcard/Android/data/<app id>/files/models`); null where
/// the platform has none.
Future<Directory?> externalModelsFolder() => _externalFolder('models');

/// `logs` beside [externalModelsFolder], where `tool/pull-phone-games.sh`
/// reads the game files with adb; null where the platform has none.
Future<Directory?> externalLogsFolder() => _externalFolder('logs');

Future<Directory?> _externalFolder(String name) async {
  final files = await getExternalStorageDirectory();
  return files == null ? null : Directory('${files.path}/$name');
}

/// The `*.gguf` files in a folder, each a model that answers with a letter only
/// and gets no rules text: our own models are trained on that prompt.
class FolderLocalModels implements LocalModels {
  /// [folder] gives the folder; null, missing or failing means no models.
  FolderLocalModels(this._folder);

  final Future<Directory?> Function() _folder;

  @override
  Future<List<ModelInfo>> list() async {
    final Directory? dir;
    try {
      dir = await _folder();
    } on Object {
      return const [];
    }
    if (dir == null || !dir.existsSync()) return const [];
    final files = [
      for (final f in dir.listSync())
        if (f is File && f.path.endsWith('.gguf')) f,
    ]..sort((a, b) => a.path.compareTo(b.path));
    return [for (final f in files) _model(f)];
  }

  static ModelInfo _model(File f) {
    final name = f.uri.pathSegments.last;
    final mb = f.lengthSync() ~/ (1024 * 1024);
    return ModelInfo(
      id: '${ModelInfo.localPrefix}$name',
      label: name.substring(0, name.length - '.gguf'.length),
      uri: f.absolute.path,
      approxMb: mb < 1 ? 1 : mb,
      mode: AnswerMode.score,
      withRules: false,
    );
  }
}
