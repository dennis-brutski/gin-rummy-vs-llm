import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/device/llamadart_models.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_llm_llamadart/gin_llm_llamadart.dart';

import 'support/fake_model_store.dart';

// Not catalog models: `delete` also removes the file from llamadart's real
// cache, which may hold those on a developer's machine.
const _a = ModelInfo(
  id: 'a',
  label: 'A',
  uri: 'hf://gin-test/none/a.gguf',
  approxMb: 1,
);
const _b = ModelInfo(
  id: 'b',
  label: 'B',
  uri: 'hf://gin-test/none/b.gguf',
  approxMb: 1,
);

/// Loads fake clients, recording each load and dispose by uri in [events].
class _FakeLoader {
  final events = <String>[];

  /// The next load throws this, once.
  Object? error;

  Future<LoadedModel> load(String uri) async {
    events.add('load $uri');
    await Future<void>.delayed(Duration.zero);
    if (error case final e?) {
      error = null;
      throw e;
    }
    events.add('loaded $uri');
    return (
      client: FakeAppLlmClient(uri),
      dispose: () async => events.add('dispose $uri'),
    );
  }

  Iterable<String> get disposed =>
      events.where((e) => e.startsWith('dispose '));
}

void main() {
  late _FakeLoader loader;
  late LlamadartModelStore store;
  setUp(() {
    loader = _FakeLoader();
    store = LlamadartModelStore(load: loader.load);
  });

  test('opening a model keeps those in alongside loaded', () async {
    final a = await store.open(_a);
    await store.open(_b, alongside: {_a.id});
    expect(loader.disposed, isEmpty);
    expect(await store.open(_a, alongside: {_b.id}), same(a));
  });

  test('opening a model first disposes those not in alongside', () async {
    await store.open(_a);
    await store.open(_b);
    expect(loader.events, [
      'load ${_a.uri}',
      'loaded ${_a.uri}',
      'dispose ${_a.uri}',
      'load ${_b.uri}',
      'loaded ${_b.uri}',
    ]);
  });

  test('opening a loaded model loads nothing again', () async {
    final a = await store.open(_a);
    expect(await store.open(_a), same(a));
    expect(loader.events, ['load ${_a.uri}', 'loaded ${_a.uri}']);
  });

  test('opening a loaded model alone disposes the others', () async {
    await store.open(_a);
    final b = await store.open(_b, alongside: {_a.id});
    expect(await store.open(_b), same(b));
    expect(loader.disposed, ['dispose ${_a.uri}']);
  });

  test('deleting a model disposes only that model', () async {
    await store.open(_a);
    final b = await store.open(_b, alongside: {_a.id});
    expect(loader.disposed, isEmpty);
    await store.delete(_a);
    expect(loader.disposed, ['dispose ${_a.uri}']);
    expect(await store.open(_b), same(b));
  });

  test('opens run one after another, also after a failed load', () async {
    loader.error = StateError('no memory');
    final failed = expectLater(store.open(_a), throwsStateError);
    final b = store.open(_b);
    final a = store.open(_a, alongside: {_b.id});
    await failed;
    await Future.wait([a, b]);
    expect(loader.events, [
      'load ${_a.uri}',
      'load ${_b.uri}',
      'loaded ${_b.uri}',
      'load ${_a.uri}',
      'loaded ${_a.uri}',
    ]);
  });

  group('a model in the local folder', () {
    late Directory dir;
    late File file;
    late ModelInfo local;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('gin_local_models');
      file = File('${dir.path}/mine.gguf')..writeAsBytesSync([1, 2, 3]);
      local = ModelInfo(
        id: 'local:mine.gguf',
        label: 'mine',
        uri: file.path,
        approxMb: 1,
      );
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('is installed while its file exists', () async {
      expect(await store.installed([local, _a]), {local.id});
      file.deleteSync();
      expect(await store.installed([local]), isEmpty);
    });

    test('opens by passing its path to the loader', () async {
      await store.open(local);
      expect(loader.events, ['load ${file.path}', 'loaded ${file.path}']);
    });

    test('delete unloads it and removes its file', () async {
      await store.open(local);
      await store.delete(local);
      expect(loader.disposed, ['dispose ${file.path}']);
      expect(file.existsSync(), isFalse);
    });

    test('delete of a file already gone does not fail', () async {
      file.deleteSync();
      await store.delete(local);
      expect(file.existsSync(), isFalse);
    });
  });

  group('the download cache', () {
    late Directory cache;
    late HttpServer server;
    late String uri;

    /// What the server answers each request with.
    late Future<void> Function(HttpResponse response) answer;

    setUp(() async {
      cache = await Directory.systemTemp.createTemp('gin_model_cache');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) => unawaited(answer(request.response)));
      uri = 'http://127.0.0.1:${server.port}/tiny.gguf';
    });
    tearDown(() async {
      await server.close(force: true);
      await cache.delete(recursive: true);
    });

    List<String> cachedFiles() => [
      for (final f in cache.listSync(recursive: true))
        if (f is File && !f.path.contains('.locks')) f.path,
    ];

    test('a finished download ends its stream, and can be deleted', () async {
      answer = (r) async {
        r.contentLength = 4;
        r.add([1, 2, 3, 4]);
        await r.close();
      };
      final progress = await downloadModel(
        uri,
        cacheDirectory: cache.path,
      ).toList().timeout(const Duration(seconds: 10));
      expect(progress.last, 1);
      expect(cachedFiles(), isNotEmpty);

      await deleteModel(uri, cacheDirectory: cache.path);
      expect(cachedFiles(), isEmpty);
    });

    group('through the store', () {
      // The SHA-256 of the bytes 1, 2, 3, 4.
      const rightSha256 =
          '9f64a747e1b97f131fabb6b447296c9b6f0201e79fb3c5356e6c77e89b6a806a';

      late LlamadartModelStore store;
      setUp(
        () => store = LlamadartModelStore(
          load: loader.load,
          cacheDirectory: cache.path,
        ),
      );

      ModelInfo model({String? sha256}) => ModelInfo(
        id: 'tiny',
        label: 'Tiny',
        uri: uri,
        approxMb: 1,
        sha256: sha256,
      );

      /// Answers with [bytes], resumable as Hugging Face's files are.
      void serve(List<int> bytes) => answer = (r) async {
        r.headers.set(HttpHeaders.etagHeader, '"v1"');
        r.contentLength = bytes.length;
        r.add(bytes);
        await r.close();
      };

      Future<List<double>> download(ModelInfo m) =>
          store.download(m).toList().timeout(const Duration(seconds: 10));

      test('a file that matches its SHA-256 is installed', () async {
        serve([1, 2, 3, 4]);
        final m = model(sha256: rightSha256);
        expect((await download(m)).last, 1);
        expect(await store.installed([m]), {m.id});

        await store.delete(m);
        expect(await store.installed([m]), isEmpty);
      });

      test('a file that does not match is an error in plain words and not '
          'installed; trying again gets the right one', () async {
        serve([4, 3, 2, 1]);
        final m = model(sha256: rightSha256);
        await expectLater(
          download(m),
          throwsA(
            isA<UnexpectedModelFileException>().having(
              (e) => '$e',
              'text',
              'the downloaded file is not the expected one',
            ),
          ),
        );
        expect(await store.installed([m]), isEmpty);
        expect(cachedFiles(), isEmpty);

        serve([1, 2, 3, 4]);
        expect((await download(m)).last, 1);
        expect(await store.installed([m]), {m.id});
      });

      test('opening a model with a SHA-256 does not hash its file again',
          () async {
        var requests = 0;
        serve([1, 2, 3, 4]);
        final right = answer;
        answer = (r) {
          requests++;
          return right(r);
        };
        await download(model(sha256: rightSha256));
        final downloadRequests = requests;

        // Other content of the same size, with a marker that calls it
        // verified: only hashing the file can tell, and would replace it.
        final file = File(
          cachedFiles().singleWhere((f) => f.endsWith('tiny.gguf')),
        )..writeAsBytesSync([4, 3, 2, 1]);
        final marker = File('${file.path}.verified.json');
        expect(marker.existsSync(), isTrue);
        final stat = file.statSync();
        marker.writeAsStringSync(
          jsonEncode({
            ...jsonDecode(marker.readAsStringSync()) as Map<String, Object?>,
            'modified_ms': stat.modified.millisecondsSinceEpoch,
            'changed_ms': stat.changed.millisecondsSinceEpoch,
          }),
        );

        // Four bytes are no model, so loading fails once it has the file.
        await expectLater(
          LlamadartClient.load(uri, cacheDirectory: cache.path),
          throwsA(anything),
        );
        expect(file.readAsBytesSync(), [4, 3, 2, 1]);
        expect(requests, downloadRequests);
      });

      test('a model without a SHA-256 is installed whatever its content',
          () async {
        serve([4, 3, 2, 1]);
        final m = model();
        expect((await download(m)).last, 1);
        expect(await store.installed([m]), {m.id});
      });

      test('another error of a model with a SHA-256 stays as it is', () async {
        answer = (r) async {
          r.statusCode = HttpStatus.notFound;
          await r.close();
        };
        await expectLater(
          download(model(sha256: rightSha256)),
          throwsA(
            isA<Exception>().having((e) => '$e', 'text', contains('HTTP 404')),
          ),
        );
      });
    });

    test('a failed download gives its error and ends its stream', () async {
      answer = (r) async {
        r.statusCode = HttpStatus.notFound;
        await r.close();
      };
      final errors = <Object>[];
      final done = Completer<void>();
      downloadModel(
        uri,
        cacheDirectory: cache.path,
      ).listen((_) {}, onError: errors.add, onDone: done.complete);
      await done.future.timeout(const Duration(seconds: 10));
      expect(errors, hasLength(1));
    });

    test('deleting after a cancelled download removes the partial file', () async {
      final cancelled = Completer<void>();
      answer = (r) async {
        r.headers.set(HttpHeaders.etagHeader, '"v1"');
        r.contentLength = 4000;
        r.bufferOutput = false;
        r.add(List.filled(1000, 1));
        await cancelled.future;
        // llamadart notices the cancel with the next bytes.
        r.add(List.filled(1000, 1));
      };
      final started = Completer<void>();
      final download = downloadModel(uri, cacheDirectory: cache.path).listen((_) {
        if (!started.isCompleted) started.complete();
      });
      await started.future;
      final stopped = download.cancel();
      cancelled.complete();
      await stopped;
      expect(cachedFiles(), contains(endsWith('.part')));

      await deleteModel(uri, cacheDirectory: cache.path);
      expect(cachedFiles(), isEmpty);
    });
  });
}
