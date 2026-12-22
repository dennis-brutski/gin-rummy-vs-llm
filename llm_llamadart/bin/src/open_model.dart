// How the tools in bin/ open a model.
import 'package:gin_llm/commands.dart';
import 'package:gin_llm_llamadart/gin_llm_llamadart.dart';
import 'package:llamadart/llamadart.dart' show LlamaUnsupportedException;

/// The [OpenModel] of a [LlamadartClient].
Future<LocalModel> openModel(String path, {required bool gpu}) async {
  try {
    final client = await LlamadartClient.load(path, gpu: gpu);
    return LocalModel(
      client: client,
      backend: client.backend,
      close: client.dispose,
    );
  } on LlamaUnsupportedException catch (e) {
    throw MissingGpuException(e.message);
  }
}
