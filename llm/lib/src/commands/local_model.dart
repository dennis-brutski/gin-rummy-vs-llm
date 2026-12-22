import 'dart:io';

import '../client.dart';

/// A model a tool has opened.
final class LocalModel {
  const LocalModel({
    required this.client,
    required this.backend,
    required this.close,
  });

  final LlmClient client;

  /// What the model runs on, such as `CPU` or `Vulkan`.
  final String backend;
  final Future<void> Function() close;
}

/// Opens the model at [path] (a path, URL or `hf://owner/repo/file`), on a GPU
/// if [gpu]. Throws a [MissingGpuException] if there is none to use.
typedef OpenModel = Future<LocalModel> Function(
  String path, {
  required bool gpu,
});

/// A model could not be opened for lack of a GPU.
final class MissingGpuException implements Exception {
  const MissingGpuException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The values of `--rules`: whether the prompt has the rules text.
const rulesValues = {'yes': true, 'no': false};

/// The values of `--device`: whether the model runs on a GPU.
const deviceValues = {'cpu': false, 'gpu': true};

/// Opens the model at [path] on [device], a key of [deviceValues], and gives
/// it to [use]; returns the exit code. What it is loading and the backend go to
/// [out]. Otherwise as [withModels].
Future<int> withModel(
  String path,
  Future<int> Function(LlmClient client) use, {
  required OpenModel open,
  required String device,
  required StringSink out,
  required StringSink err,
}) {
  out.writeln('loading $path on $device (the first run downloads it)');
  return withModels(
    [path],
    (clients) => use(clients.single),
    open: open,
    gpu: deviceValues[device]!,
    out: out,
    err: err,
  );
}

/// Opens the models at [paths], writes their backends to [out] and gives them
/// to [use]; returns the exit code. A missing GPU goes to [err] and gives exit
/// code 1. Every opened model is closed, also after an error.
Future<int> withModels(
  List<String> paths,
  Future<int> Function(List<LlmClient> clients) use, {
  required OpenModel open,
  required bool gpu,
  required StringSink out,
  required StringSink err,
}) async {
  // Each model is opened inside the try of the one before it.
  Future<int> openFrom(List<LocalModel> models) async {
    if (models.length == paths.length) {
      out.writeln('backend: ${models.map((m) => m.backend).join(', ')}');
      return use([for (final m in models) m.client]);
    }
    final model = await open(paths[models.length], gpu: gpu);
    try {
      return await openFrom([...models, model]);
    } finally {
      await model.close();
    }
  }

  try {
    return await openFrom(const []);
  } on MissingGpuException catch (e) {
    err.writeln(e.message);
    return 1;
  }
}

/// Gives [write] the file at [path], overwritten, and closes it, also after an
/// error.
Future<T> withOutput<T>(
  String path,
  Future<T> Function(IOSink file) write,
) async {
  final file = File(path).openWrite();
  try {
    return await write(file);
  } finally {
    await file.close();
  }
}
