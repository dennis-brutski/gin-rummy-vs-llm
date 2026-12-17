import 'dart:async';
import 'dart:io';

import 'package:llamadart/llamadart.dart';

/// The manager of llamadart's default cache directory.
///
/// On a phone only the app can write that directory, so llamadart may trust
/// its own note that a file was verified. Otherwise it hashes a file that has
/// a SHA-256, up to 3 GB, every time it is loaded. On a PC other programs
/// share the directory, so the note is not trusted there.
final DefaultModelDownloadManager _defaultManager = () {
  final manager = DefaultModelDownloadManager();
  return Platform.isAndroid || Platform.isIOS
      ? DefaultModelDownloadManager.appPrivate(
          cacheDirectory: manager.defaultCacheDirectory,
        )
      : manager;
}();

/// The manager that downloads, loads, lists and deletes the models in
/// [cacheDirectory], by default llamadart's own.
///
/// Give llamadart the directory only through this: with
/// `ModelLoadOptions.cacheDirectory` it hashes the file on every load.
DefaultModelDownloadManager modelManager([String? cacheDirectory]) =>
    cacheDirectory == null
    ? _defaultManager
    : DefaultModelDownloadManager.appPrivate(cacheDirectory: cacheDirectory);

/// A download whose content does not have the SHA-256 it must have.
class UnexpectedModelFileException implements Exception {
  const UnexpectedModelFileException();

  @override
  String toString() => 'the downloaded file is not the expected one';
}

/// Downloads the model at [modelUri] (`hf://owner/repo/file`) into the cache
/// [LlamadartClient.load] uses. Emits the fraction done (0–1) while it runs
/// and 1 when the file is complete; a failure is the stream's error.
///
/// With [sha256], a file whose content has another one is dropped and the
/// error is an [UnexpectedModelFileException].
///
/// Cancelling the subscription stops the download; the cancel's future
/// completes once llamadart no longer writes the file.
///
/// [cacheDirectory] is for tests; the default is llamadart's own.
Stream<double> downloadModel(
  String modelUri, {
  String? sha256,
  String? cacheDirectory,
}) {
  final cancel = ModelDownloadCancelToken();
  final out = StreamController<double>();
  // Must not wait for `out.close()`: that completes only after `onCancel`,
  // which also runs when the stream ends and waits for this.
  final done = modelManager(cacheDirectory)
      .ensureModel(
        ModelSource.parse(modelUri),
        options: ModelLoadOptions(
          sha256: sha256,
          cancelToken: cancel,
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
          out.addError(_isMismatch(e) ? const UnexpectedModelFileException() : e, st);
          unawaited(out.close());
        },
      );
  out.onCancel = () {
    cancel.cancel();
    return done;
  };
  return out.stream;
}

/// Whether [e] is llamadart's error for a file with another SHA-256. It has
/// no type of its own, only this message.
bool _isMismatch(Object e) =>
    e is LlamaModelException && e.message.startsWith('Checksum mismatch');

/// Those of [modelUris] whose file is completely in the cache. A partial
/// download is not listed.
///
/// [cacheDirectory] is for tests; the default is llamadart's own.
Future<Set<String>> cachedModels(
  Iterable<String> modelUris, {
  String? cacheDirectory,
}) async {
  final entries = await modelManager(cacheDirectory).list();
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
  final manager = modelManager(cacheDirectory);
  await manager.remove(source.cacheKey);
  // `remove` skips a directory without metadata, which llamadart writes only
  // once a download is complete.
  final left = Directory(
    '${manager.defaultCacheDirectory}/${source.cacheDirectoryName}',
  );
  if (await left.exists()) await left.delete(recursive: true);
}
