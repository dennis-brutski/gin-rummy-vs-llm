import 'dart:async';
import 'dart:io';

import 'package:llamadart/llamadart.dart';

/// The cache [LlamadartClient.load] reads from: llamadart's default.
final DefaultModelDownloadManager _manager = DefaultModelDownloadManager();

/// Downloads the model at [modelUri] (`hf://owner/repo/file`) into the cache
/// [LlamadartClient.load] uses. Emits the fraction done (0–1) while it runs
/// and 1 when the file is complete; a failure is the stream's error.
///
/// Cancelling the subscription stops the download; the cancel's future
/// completes once llamadart no longer writes the file.
///
/// [cacheDirectory] is for tests; the default is llamadart's own.
Stream<double> downloadModel(String modelUri, {String? cacheDirectory}) {
  final cancel = ModelDownloadCancelToken();
  final out = StreamController<double>();
  // Must not wait for `out.close()`: that completes only after `onCancel`,
  // which also runs when the stream ends and waits for this.
  final done = _manager
      .ensureModel(
        ModelSource.parse(modelUri),
        options: ModelLoadOptions(
          cancelToken: cancel,
          cacheDirectory: cacheDirectory,
        ),
        onProgress: (p) {
          final f = p.fraction;
          if (f != null && !out.isClosed) out.add(f);
        },
      )
      .then(
        (_) {
          if (cancel.isCancelled) return;
          out.add(1);
          unawaited(out.close());
        },
        onError: (Object e, StackTrace st) {
          // Cancelling causes an error nobody listens for.
          if (cancel.isCancelled) return;
          out.addError(e, st);
          unawaited(out.close());
        },
      );
  out.onCancel = () {
    cancel.cancel();
    return done;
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

/// Removes the model at [modelUri] from the cache, also what a cancelled or
/// failed download left of it.
///
/// [cacheDirectory] is for tests; the default is llamadart's own.
Future<void> deleteModel(String modelUri, {String? cacheDirectory}) async {
  final source = ModelSource.parse(modelUri);
  await _manager.remove(source.cacheKey, cacheDirectory: cacheDirectory);
  // `remove` skips a directory without metadata, which llamadart writes only
  // once a download is complete.
  final root = cacheDirectory ?? _manager.defaultCacheDirectory;
  final left = Directory('$root/${source.cacheDirectoryName}');
  if (await left.exists()) await left.delete(recursive: true);
}
