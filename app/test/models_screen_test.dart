import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/hugging_face.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/models/model_downloads.dart';
import 'package:gin_app/src/ui/models_screen.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:gin_llm_llamadart/gin_llm_llamadart.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_device_services.dart';
import 'support/fake_model_store.dart';
import 'support/memory_added_models_file.dart';

ModelInfo _model(String id) => modelCatalog.firstWhere((m) => m.id == id);

Future<ModelDownloads> _pump(
  WidgetTester tester,
  FakeModelStore store,
  FakeDeviceServices device, {
  ModelCatalog? catalog,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final downloads = ModelDownloads(
    store: store,
    catalog: catalog ?? builtInCatalog(),
    device: device,
  );
  await downloads.refresh();
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: ModelsScreen(
        downloads: downloads,
        catalog: downloads.catalog,
        hf: HttpHuggingFace(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return downloads;
}

void main() {
  late FakeDeviceServices device;
  setUp(() => device = FakeDeviceServices());
  tearDown(() => device.dispose());

  test('catalog lists the two models with their hf URIs', () {
    expect(
      [for (final m in modelCatalog) m.uri],
      [
        'hf://unsloth/gemma-4-E2B-it-GGUF'
            '@0314792d7f1f7e229411f620751375812bb9faf2'
            '/gemma-4-E2B-it-Q4_K_M.gguf',
        'hf://unsloth/Qwen3.5-0.8B-GGUF'
            '@6ab461498e2023f6e3c1baea90a8f0fe38ab64d0'
            '/Qwen3.5-0.8B-Q4_K_M.gguf',
      ],
    );
    expect([for (final m in modelCatalog) m.approxMb], [3100, 530]);
    expect(
      [for (final m in modelCatalog) m.label],
      ['Gemma 4 E2B', 'Qwen3.5 0.8B'],
    );
    expect({for (final m in modelCatalog) m.id}.length, 2);
  });

  test('the two models have the SHA-256 of their file', () {
    expect(
      [for (final m in modelCatalog) m.sha256],
      [
        '740185b21d22ceb83a11c3aa62ad5842ef32c70f6096d756bbee85a1e4ec34b8',
        'bd258782e35f7f458f8aced1adc053e6e92e89bc735ba3be89d38a06121dc517',
      ],
    );
  });

  testWidgets('a download with another content than expected says so', (
    tester,
  ) async {
    final store = FakeModelStore();
    final m = modelCatalog[0];
    await _pump(tester, store, device);
    await tester.tap(find.bySemanticsLabel('Download ${m.label}'));
    await tester.pump();
    await store.fail(m, '${const UnexpectedModelFileException()}');
    await tester.pumpAndSettle();

    expect(
      find.text('Failed: the downloaded file is not the expected one'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Retry ${m.label}'), findsOneWidget);
  });

  testWidgets('warns above the built-in models that they play badly', (
    tester,
  ) async {
    await _pump(tester, FakeModelStore(), device);

    const warning =
        'These models are not trained for gin. Small models that are not '
        'trained for gin play very badly.';
    expect(find.text(warning), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(warning)).dy,
      lessThan(tester.getTopLeft(find.text(modelCatalog.first.label)).dy),
    );
    // With only built-in models there is nothing to set apart.
    expect(find.text('Your models'), findsNothing);
  });

  testWidgets('one row per model with size and state', (tester) async {
    final store = FakeModelStore(installed: {modelCatalog[1].id});
    await _pump(tester, store, device);

    for (final m in modelCatalog) {
      expect(find.text(m.label), findsOneWidget);
      expect(find.text('~${m.approxMb} MB'), findsOneWidget);
    }
    expect(find.text('Installed'), findsOneWidget);
    expect(find.text('Not downloaded'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Delete ${modelCatalog[1].label}'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Download ${modelCatalog[0].label}'),
      findsOneWidget,
    );
  });

  testWidgets('an added model has its row after the built-in ones', (
    tester,
  ) async {
    const added = ModelInfo(
      id: 'hf://someone/Tiny-GGUF/Tiny-Q4_K_M.gguf',
      label: 'Tiny Q4_K_M',
      uri: 'hf://someone/Tiny-GGUF/Tiny-Q4_K_M.gguf',
      approxMb: 120,
    );
    final catalog = builtInCatalog();
    await catalog.add(added);
    await _pump(
      tester,
      FakeModelStore(installed: {added.id}),
      device,
      catalog: catalog,
    );

    expect(find.text(added.label), findsOneWidget);
    expect(find.text('~${added.approxMb} MB'), findsOneWidget);
    expect(find.text('Installed'), findsOneWidget);
    expect(find.bySemanticsLabel('Delete ${added.label}'), findsOneWidget);
  });

  testWidgets('download shows progress then Installed', (tester) async {
    final store = FakeModelStore();
    final m = _model(modelCatalog[0].id);
    final downloads = await _pump(tester, store, device);

    await tester.tap(find.bySemanticsLabel('Download ${m.label}'));
    await tester.pump();
    expect(store.downloads, [m.id]);
    expect(find.text('Downloading 0%'), findsOneWidget);
    expect(device.isAwake, isTrue);

    store.progress(m, 0.42);
    await tester.pump();
    expect(find.text('Downloading 42%'), findsOneWidget);

    await store.finish(m);
    await tester.pumpAndSettle();
    expect(find.text('Installed'), findsOneWidget);
    expect(downloads.installed, contains(m.id));
    expect(find.bySemanticsLabel('Delete ${m.label}'), findsOneWidget);
    expect(device.isAwake, isFalse);
  });

  testWidgets('failed download offers retry', (tester) async {
    final store = FakeModelStore();
    final m = _model(modelCatalog[0].id);
    final downloads = await _pump(tester, store, device);

    await tester.tap(find.bySemanticsLabel('Download ${m.label}'));
    await tester.pump();
    store.progress(m, 0.5);
    await tester.pump();
    await store.fail(m, 'Network lost');
    await tester.pumpAndSettle();

    expect(find.text('Failed: Network lost'), findsOneWidget);
    expect(downloads.installed, isNot(contains(m.id)));
    expect(find.text('Installed'), findsNothing);
    expect(device.isAwake, isFalse);

    await tester.tap(find.bySemanticsLabel('Retry ${m.label}'));
    await tester.pump();
    expect(store.downloads, [m.id, m.id]);
    expect(find.text('Downloading 0%'), findsOneWidget);

    await store.finish(m);
    await tester.pumpAndSettle();
    expect(find.text('Installed'), findsOneWidget);
  });

  testWidgets('delete asks first', (tester) async {
    final m = _model(modelCatalog[1].id);
    final store = FakeModelStore(installed: {m.id});
    await _pump(tester, store, device);

    await tester.tap(find.bySemanticsLabel('Delete ${m.label}'));
    await tester.pumpAndSettle();
    expect(find.text('Delete ${m.label}?'), findsOneWidget);
    expect(store.deleted, isEmpty);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(store.deleted, isEmpty);
    expect(find.text('Installed'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Delete ${m.label}'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Confirm delete'));
    await tester.pumpAndSettle();
    expect(store.deleted, [m.id]);
    expect(find.text('Installed'), findsNothing);
    expect(find.text('Not downloaded'), findsNWidgets(2));
  });

  group('deleting an added model', () {
    const added = ModelInfo(
      id: 'hf://someone/Tiny-GGUF/Tiny-Q4_K_M.gguf',
      label: 'Tiny Q4_K_M',
      uri: 'hf://someone/Tiny-GGUF/Tiny-Q4_K_M.gguf',
      approxMb: 120,
    );

    Future<void> confirmDelete(WidgetTester tester) async {
      await tester.scrollUntilVisible(
        find.bySemanticsLabel('Delete ${added.label}'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      // A download's spinner never settles: frames are pumped instead.
      await tester.tap(find.bySemanticsLabel('Delete ${added.label}'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.bySemanticsLabel('Confirm delete'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('removes its file and its entry', (tester) async {
      final catalog = builtInCatalog();
      await catalog.add(added);
      final store = FakeModelStore(installed: {added.id});
      await _pump(tester, store, device, catalog: catalog);

      await confirmDelete(tester);

      expect(store.deleted, [added.id]);
      expect(catalog.byId(added.id), isNull);
      expect(find.text(added.label), findsNothing);
    });

    testWidgets('while it downloads: the download stops', (tester) async {
      final catalog = builtInCatalog();
      await catalog.add(added);
      final store = FakeModelStore();
      final downloads = await _pump(tester, store, device, catalog: catalog);

      downloads.download(added);
      store.progress(added, 0.3);
      await tester.pump();
      expect(find.text('Downloading 30%'), findsOneWidget);

      await confirmDelete(tester);

      expect(store.deleted, [added.id]);
      expect(catalog.byId(added.id), isNull);
      expect(downloads.stateOf(added), isA<NotDownloaded>());
      expect(device.isAwake, isFalse);
      expect(find.text(added.label), findsNothing);

      store.progress(added, 0.6);
      await tester.pump();
      expect(downloads.stateOf(added), isA<NotDownloaded>());
      expect(device.isAwake, isFalse);
    });

    testWidgets('while it downloads: the file is removed once it stopped', (
      tester,
    ) async {
      final catalog = builtInCatalog();
      await catalog.add(added);
      final store = _SlowCancelStore();
      final downloads = await _pump(tester, store, device, catalog: catalog);

      downloads.download(added);
      await tester.pump();
      final deleting = downloads.delete(added);
      await tester.pump();
      expect(store.cancelled, isTrue);
      expect(store.deleted, isEmpty);

      store.stopped.complete();
      await deleting;
      expect(store.deleted, [added.id]);
      expect(catalog.byId(added.id), isNull);
    });

    testWidgets('while it waits for the download to stop: no new download', (
      tester,
    ) async {
      final catalog = builtInCatalog();
      await catalog.add(added);
      final store = _SlowCancelStore();
      final downloads = await _pump(tester, store, device, catalog: catalog);

      downloads.download(added);
      await tester.pump();
      final deleting = downloads.delete(added);
      downloads.download(added);
      final again = downloads.delete(added);
      await tester.pump();
      expect(store.downloads, [added.id]);
      expect(store.deleted, isEmpty);
      expect(device.isAwake, isFalse);

      store.stopped.complete();
      await deleting;
      await again;
      expect(store.deleted, [added.id]);
      expect(catalog.byId(added.id), isNull);
      expect(downloads.stateOf(added), isA<NotDownloaded>());

      // Added again later, it downloads as any other.
      await catalog.add(added);
      downloads.download(added);
      expect(store.downloads, [added.id, added.id]);
    });

    testWidgets('while it waits for the download to stop: Deleting…', (
      tester,
    ) async {
      final catalog = builtInCatalog();
      await catalog.add(added);
      final store = _SlowCancelStore();
      final downloads = await _pump(tester, store, device, catalog: catalog);

      downloads.download(added);
      await tester.pump();
      await confirmDelete(tester);

      expect(store.deleted, isEmpty);
      expect(downloads.stateOf(added), isA<Deleting>());
      expect(find.text(added.label), findsOneWidget);
      expect(find.text('Deleting…'), findsOneWidget);
      for (final button in ['Delete', 'Download', 'Retry']) {
        expect(find.bySemanticsLabel('$button ${added.label}'), findsNothing);
      }

      store.stopped.complete();
      await tester.pumpAndSettle();
      expect(store.deleted, [added.id]);
      expect(find.text('Deleting…'), findsNothing);
      expect(find.text(added.label), findsNothing);
    });

    testWidgets('a built-in model is Not downloaded once deleted', (
      tester,
    ) async {
      final m = _model(modelCatalog[0].id);
      final store = _SlowCancelStore();
      final downloads = await _pump(tester, store, device);

      downloads.download(m);
      await tester.pump();
      final deleting = downloads.delete(m);
      await tester.pump();
      expect(find.text('Deleting…'), findsOneWidget);
      expect(find.bySemanticsLabel('Download ${m.label}'), findsNothing);

      store.stopped.complete();
      await deleting;
      await tester.pumpAndSettle();
      expect(find.text('Deleting…'), findsNothing);
      expect(find.text('Not downloaded'), findsNWidgets(2));
      expect(find.bySemanticsLabel('Download ${m.label}'), findsOneWidget);
    });

    testWidgets('a delete that fails gives the row its buttons back', (
      tester,
    ) async {
      final catalog = builtInCatalog();
      await catalog.add(added);
      final store = _SlowCancelStore();
      final downloads = await _pump(tester, store, device, catalog: catalog);

      downloads.download(added);
      await tester.pump();
      final failure = expectLater(downloads.delete(added), throwsStateError);
      await tester.pump();
      expect(find.text('Deleting…'), findsOneWidget);

      store.stopped.completeError(StateError('file is locked'));
      await failure;
      await tester.pumpAndSettle();
      expect(find.text('Deleting…'), findsNothing);
      expect(find.bySemanticsLabel('Delete ${added.label}'), findsOneWidget);
      expect(find.bySemanticsLabel('Download ${added.label}'), findsOneWidget);
    });

    testWidgets('after a failed download', (tester) async {
      final catalog = builtInCatalog();
      await catalog.add(added);
      final store = FakeModelStore();
      final downloads = await _pump(tester, store, device, catalog: catalog);

      downloads.download(added);
      await tester.pump();
      await store.fail(added, 'Network lost');
      await tester.pumpAndSettle();
      expect(find.text('Failed: Network lost'), findsOneWidget);

      await confirmDelete(tester);

      expect(store.deleted, [added.id]);
      expect(catalog.byId(added.id), isNull);
      expect(downloads.stateOf(added), isA<NotDownloaded>());
      expect(find.text(added.label), findsNothing);
    });

    testWidgets('a built-in model stays in the list', (tester) async {
      final m = _model(modelCatalog[0].id);
      final catalog = builtInCatalog();
      final store = FakeModelStore(installed: {m.id});
      final downloads = await _pump(tester, store, device, catalog: catalog);

      await downloads.delete(m);

      expect(store.deleted, [m.id]);
      expect(catalog.models, modelCatalog);
    });
  });

  group('a model in the local folder', () {
    const local = ModelInfo(
      id: 'local:mine.gguf',
      label: 'mine',
      uri: '/models/mine.gguf',
      approxMb: 535,
      mode: AnswerMode.score,
      withRules: false,
    );

    testWidgets('is listed last, installed, with Delete and no Download', (
      tester,
    ) async {
      final catalog = ModelCatalog(
        file: MemoryAddedModelsFile(),
        local: MemoryLocalModels([local]),
      );
      final store = FakeModelStore(installed: {local.id});
      await _pump(tester, store, device, catalog: catalog);

      expect(catalog.models.last, local);
      await tester.scrollUntilVisible(
        find.text(local.label),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('~${local.approxMb} MB'), findsOneWidget);
      expect(find.text('Installed'), findsOneWidget);
      expect(find.bySemanticsLabel('Delete ${local.label}'), findsOneWidget);
      expect(find.bySemanticsLabel('Download ${local.label}'), findsNothing);
    });

    testWidgets('is listed below the warned built-in models, under its own '
        'heading', (tester) async {
      final catalog = ModelCatalog(
        file: MemoryAddedModelsFile(),
        local: MemoryLocalModels([local]),
      );
      await _pump(
        tester,
        FakeModelStore(installed: {local.id}),
        device,
        catalog: catalog,
      );

      double top(Finder f) => tester.getTopLeft(f).dy;
      final warning = find.textContaining('not trained for gin');
      final heading = find.text('Your models', skipOffstage: false);
      final lastBuiltIn = find.text(
        modelCatalog.last.label,
        skipOffstage: false,
      );
      final row = find.text(local.label, skipOffstage: false);
      expect(warning, findsOneWidget);
      expect(heading, findsOneWidget);
      expect(top(warning), lessThan(top(lastBuiltIn)));
      expect(top(lastBuiltIn), lessThan(top(heading)));
      expect(top(heading), lessThan(top(row)));
    });

    testWidgets('whose file is gone offers no Download', (tester) async {
      final catalog = ModelCatalog(
        file: MemoryAddedModelsFile(),
        local: MemoryLocalModels([local]),
      );
      await _pump(tester, FakeModelStore(), device, catalog: catalog);

      await tester.scrollUntilVisible(
        find.text(local.label),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.bySemanticsLabel('Download ${local.label}'), findsNothing);
      expect(find.bySemanticsLabel('Delete ${local.label}'), findsOneWidget);
    });

    testWidgets('delete removes its file and its row', (tester) async {
      final folder = MemoryLocalModels([local]);
      final catalog = ModelCatalog(
        file: MemoryAddedModelsFile(),
        local: folder,
      );
      final store = _FolderStore(folder, installed: {local.id});
      await _pump(tester, store, device, catalog: catalog);

      await tester.scrollUntilVisible(
        find.bySemanticsLabel('Delete ${local.label}'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.bySemanticsLabel('Delete ${local.label}'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Confirm delete'));
      await tester.pumpAndSettle();

      expect(store.deleted, [local.id]);
      expect(catalog.byId(local.id), isNull);
      expect(find.text(local.label), findsNothing);
    });

    testWidgets('a file put in the folder is listed after pulling to '
        'refresh', (tester) async {
      final folder = MemoryLocalModels();
      final catalog = ModelCatalog(
        file: MemoryAddedModelsFile(),
        local: folder,
      );
      final store = FakeModelStore(installed: {local.id});
      await _pump(tester, store, device, catalog: catalog);
      expect(catalog.byId(local.id), isNull);

      folder.models = [local];
      await tester.fling(
        find.byType(Scrollable).first,
        const Offset(0, 400),
        1000,
      );
      await tester.pumpAndSettle();

      expect(catalog.byId(local.id), local);
      expect(find.text(local.label, skipOffstage: false), findsOneWidget);
    });
  });
}

/// A store whose download takes until [stopped] completes to stop once
/// cancelled, as a real download does.
class _SlowCancelStore extends FakeModelStore {
  final stopped = Completer<void>();
  bool cancelled = false;

  @override
  Stream<double> download(ModelInfo m) {
    downloads.add(m.id);
    final c = StreamController<double>();
    c.onCancel = () {
      cancelled = true;
      return stopped.future;
    };
    return c.stream;
  }
}

/// A [FakeModelStore] whose delete also takes a model out of [folder], as
/// deleting a local model's file does.
class _FolderStore extends FakeModelStore {
  _FolderStore(this.folder, {super.installed});

  final MemoryLocalModels folder;

  @override
  Future<void> delete(ModelInfo m) async {
    await super.delete(m);
    folder.models.removeWhere((f) => f.id == m.id);
  }
}
