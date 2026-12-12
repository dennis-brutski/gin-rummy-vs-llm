import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/device/llamadart_models.dart';
import 'package:gin_app/src/models/model_catalog.dart';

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
}
