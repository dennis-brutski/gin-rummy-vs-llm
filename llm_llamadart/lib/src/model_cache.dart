import 'dart:async';
import 'dart:io';

import 'package:llamadart/llamadart.dart';

/// The cache [LlamadartClient.load] reads from: llamadart's default.
final ModelDownloadManager _manager = DefaultModelDownloadManager();

/// Downloads the model at [modelUri] (`hf://owner/repo/file`) into the cache
/// [LlamadartClient.load] uses. Emits the fraction done (0–1) while it runs
/// and 1 when the file is complete; a failure is the stream's error.
///
/// Cancelling the subscription stops the download; the cancel's future
/// completes once llamadart no longer writes the file.
Stream<double> downloadModel(String modelUri) {
  final cancel = ModelDownloadCancelToken();
  final out = StreamController<double>();
  final done = _manager
      .ensureModel(
        ModelSource.parse(modelUri),
        options: ModelLoadOptions(cancelToken: cancel),
        onProgress: (p) {
          final f = p.fraction;
          if (f != null && !out.isClosed) out.add(f);
        },
      )
      .then(
        (_) {
          if (out.isClosed) return null;
          out.add(1);
          return out.close();
        },
        onError: (Object e, StackTrace st) {
          // Cancelling causes an error nobody listens for.
          if (cancel.isCancelled || out.isClosed) return null;
          out.addError(e, st);
          return out.close();
        },
      );
  out.onCancel = () {
    cancel.cancel();
    return done.then((_) {}, onError: (Object _) {});
  };
  return out.stream;
}

/// Those of [modelUris] whose file is completely in the cache. A partial
/// download is not listed.
Future<Set<String>> cachedModels(Iterable<String> modelUris) async {
  final entries = await _manager.list();
  final complete = {
    for (final e in entries)
      if (await File(e.filePath).exists()) e.cacheKey,
  };
  return {
    for (final uri in modelUris)
      if (complete.contains(ModelSource.parse(uri).cacheKey)) uri,
  };
}

/// Removes the model at [modelUri] from the cache.
Future<void> deleteModel(String modelUri) =>
    _manager.remove(ModelSource.parse(modelUri).cacheKey);
