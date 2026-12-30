import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/device/added_models_file.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_llm/gin_llm.dart';

import 'support/fake_device_services.dart';
import 'support/memory_added_models_file.dart';

const _added = ModelInfo(
  id: 'hf://someone/Tiny-GGUF/Tiny-Q4_K_M.gguf',
  label: 'Tiny Q4_K_M',
  uri: 'hf://someone/Tiny-GGUF/Tiny-Q4_K_M.gguf',
  approxMb: 120,
);

void _expectSameFields(ModelInfo a, ModelInfo b) {
  expect(a.id, b.id);
  expect(a.label, b.label);
  expect(a.uri, b.uri);
  expect(a.approxMb, b.approxMb);
  expect(a.mode, b.mode);
  expect(a.withRules, b.withRules);
}

const _local = ModelInfo(
  id: 'local:mine.gguf',
  label: 'mine',
  uri: '/models/mine.gguf',
  approxMb: 535,
  mode: AnswerMode.score,
  withRules: false,
);

void main() {
  // The one place that pins these fields: other tests take them from the
  // catalog. The checksum is that of the file at the pinned commit.
  test('a new installation has the model trained for this app', () async {
    final catalog = ModelCatalog(file: MemoryAddedModelsFile());
    await catalog.load();
    expect(catalog.models, modelCatalog);
    final m = catalog.models.single;
    expect(catalog.isAdded(m), isFalse);
    expect(m.id, 'gin-qwen3.5-0.8b');
    expect(m.label, 'Gin Rummy 0.8B');
    expect(
      m.uri,
      'hf://dennis-brutski/gin-rummy-qwen3.5-0.8b-gguf'
      '@ee2ec275c69133277be0c083b9c257db27771397'
      '/gin-rummy-qwen3.5-0.8b-Q4_K_M.gguf',
    );
    expect(m.approxMb, 535);
    expect(
      m.sha256,
      'f19ac9efaea9b49617c16cb62f7a45d1090fa636fb9756438c7a592270fb1f49',
    );
    expect(m.mode, AnswerMode.score);
    expect(m.withRules, isFalse);
    expect(
      m.description,
      'A small language model trained for this app. Weaker than the bots, and '
      'gives no reasons.',
    );
  });

  test('models are the built-in ones when nothing was added', () async {
    final catalog = builtInCatalog();
    await catalog.load();
    expect(catalog.models, testModels);
    expect(catalog.isAdded(testModels[0]), isFalse);
  });

  test('an added model comes last, is found, and is saved', () async {
    final file = MemoryAddedModelsFile();
    final catalog = ModelCatalog(file: file, builtIn: testModels);
    await catalog.load();
    var notified = 0;
    catalog.addListener(() => notified++);
    await catalog.add(_added);

    expect(notified, greaterThan(0));
    expect(catalog.models.length, testModels.length + 1);
    expect(catalog.models.last, _added);
    expect(catalog.byId(_added.id), _added);
    expect(catalog.label(_added.id), _added.label);
    expect(catalog.isAdded(_added), isTrue);

    final again = ModelCatalog(file: file, builtIn: testModels);
    await again.load();
    expect(again.models.length, testModels.length + 1);
    _expectSameFields(again.models.last, _added);
    expect(again.isAdded(again.models.last), isTrue);
    expect(again.label(_added.id), _added.label);
  });

  test('add ignores a model whose uri differs from a known one only in case',
      () async {
    final catalog = builtInCatalog();
    await catalog.load();
    final known = testModels[0];
    await catalog.add(
      ModelInfo(
        id: known.uri.toLowerCase(),
        label: 'again',
        uri: known.uri.toLowerCase(),
        approxMb: known.approxMb,
      ),
    );
    expect(catalog.models, testModels);
  });

  test('hasUri finds built-in and added models, ignoring case', () async {
    final catalog = builtInCatalog();
    expect(catalog.hasUri(testModels[0].uri.toUpperCase()), isTrue);
    expect(catalog.hasUri(_added.uri), isFalse);
    await catalog.add(_added);
    expect(catalog.hasUri(_added.uri.toLowerCase()), isTrue);
  });

  for (final (link, known) in [
    ('hf://tester/Terse-0.8B-GGUF/Terse-0.8B-Q4_K_M.gguf', true),
    ('HF://TESTER/terse-0.8b-gguf/terse-0.8b-q4_k_m.GGUF', true),
    ('hf://tester/Terse-0.8B-GGUF@other/Terse-0.8B-Q4_K_M.gguf', true),
    ('hf://tester/Terse-0.8B-GGUF/Terse-0.8B-Q8_0.gguf', false),
    ('hf://tester/Terse-0.8B-GGUF/@x/Terse-0.8B-Q4_K_M.gguf', false),
  ]) {
    test('hasUri, whatever the commit: $link is '
        '${known ? 'built in' : 'unknown'}', () {
      final catalog = builtInCatalog();
      expect(catalog.hasUri(link), known);
    });
  }

  test('remove drops an added model and saves that', () async {
    final file = MemoryAddedModelsFile();
    final catalog = ModelCatalog(file: file, builtIn: testModels);
    await catalog.load();
    await catalog.add(_added);
    await catalog.remove(_added);

    expect(catalog.models, testModels);
    expect(catalog.byId(_added.id), isNull);
    expect(catalog.label(_added.id), _added.id);

    final again = ModelCatalog(file: file, builtIn: testModels);
    await again.load();
    expect(again.models, testModels);
  });

  test('label names built-in bots, models, the human and unknown ids', () {
    final catalog = builtInCatalog();
    expect(catalog.label('human'), 'You');
    expect(catalog.label('level1'), 'Level 1 bot');
    expect(catalog.label(testModels[0].id), testModels[0].label);
    expect(catalog.label('gone-model'), 'gone-model');
    expect(catalog.byId(testModels[1].id), testModels[1]);
  });

  for (final text in [null, '', 'not json']) {
    test('load with ${text == null ? 'no file' : "'$text'"} gives the '
        'built-in models', () async {
      final catalog = ModelCatalog(
        file: MemoryAddedModelsFile(text),
        builtIn: testModels,
      );
      await catalog.load();
      expect(catalog.models, testModels);
    });
  }

  test('load with a file that cannot be read gives the built-in models', () async {
    final catalog = ModelCatalog(
      file: UnreadableAddedModelsFile(),
      builtIn: testModels,
    );
    await catalog.load();
    expect(catalog.models, testModels);
  });

  test('toJson and fromJson keep every field', () {
    const scored = ModelInfo(
      id: 'hf://a/b/c.gguf',
      label: 'C',
      uri: 'hf://a/b/c.gguf',
      approxMb: 530,
      mode: AnswerMode.score,
      withRules: false,
    );
    _expectSameFields(ModelInfo.fromJson(scored.toJson()), scored);
    _expectSameFields(ModelInfo.fromJson(_added.toJson()), _added);
    expect(scored.toJson()['mode'], AnswerMode.score.wire);
    expect(_added.toJson()['mode'], isNull);
  });

  group('opponentDetail', () {
    ModelInfo model(AnswerMode? mode) => ModelInfo(
      id: 'm',
      label: 'M',
      uri: 'hf://a/b/m.gguf',
      approxMb: 510,
      mode: mode,
    );

    test('a score-mode model plays without reasons', () {
      for (final app in AnswerMode.values) {
        expect(
          opponentDetail(model(AnswerMode.score), app),
          '~510 MB · No reasons',
        );
      }
    });

    test('a model in a reason mode gives its size only', () {
      for (final app in AnswerMode.values) {
        expect(opponentDetail(model(AnswerMode.jsonReason), app), '~510 MB');
      }
    });

    test('a model without a fixed mode follows the app setting', () {
      expect(
        opponentDetail(model(null), AnswerMode.score),
        '~510 MB · No reasons',
      );
      expect(opponentDetail(model(null), AnswerMode.jsonReason), '~510 MB');
    });

    test('a bot keeps its detail', () {
      expect(opponentDetail(level1Bot, AnswerMode.score), level1Bot.detail);
    });
  });

  group('on the phone', () {
    late FakeDeviceServices device;
    setUp(() => device = FakeDeviceServices());
    tearDown(() => device.dispose());

    test('nothing saved reads as null', () async {
      expect(await DocumentsAddedModelsFile(device).read(), isNull);
    });

    test('added models are saved in added_models.json', () async {
      final catalog = ModelCatalog(file: DocumentsAddedModelsFile(device));
      await catalog.add(_added);
      expect(
        File('${device.dir.path}/added_models.json').existsSync(),
        isTrue,
      );
      final again = ModelCatalog(file: DocumentsAddedModelsFile(device));
      await again.load();
      expect(again.byId(_added.id)?.label, _added.label);
    });
  });

  group('local models', () {
    test('come after the built-in and added ones', () async {
      final catalog = ModelCatalog(
        file: MemoryAddedModelsFile(),
        builtIn: testModels,
        local: MemoryLocalModels([_local]),
      );
      await catalog.load();
      await catalog.add(_added);
      expect(catalog.models, [...testModels, _added, _local]);
      expect(catalog.byId(_local.id), _local);
      expect(catalog.label(_local.id), _local.label);
      expect(catalog.isAdded(_local), isFalse);
    });

    test('are read again on loadLocal, and a removed one is gone', () async {
      final folder = MemoryLocalModels([_local]);
      final catalog = ModelCatalog(
        file: MemoryAddedModelsFile(),
        builtIn: testModels,
        local: folder,
      );
      await catalog.load();
      var notified = 0;
      catalog.addListener(() => notified++);

      folder.models = [];
      await catalog.loadLocal();

      expect(notified, greaterThan(0));
      expect(catalog.models, testModels);
      expect(catalog.label(_local.id), _local.id);
    });

    test('a folder that fails to list gives none', () async {
      final catalog = ModelCatalog(
        file: MemoryAddedModelsFile(),
        builtIn: testModels,
        local: _FailingLocalModels(),
      );
      await catalog.load();
      expect(catalog.models, testModels);
    });

    test('none without a folder', () async {
      final catalog = builtInCatalog();
      await catalog.loadLocal();
      expect(catalog.models, testModels);
    });
  });
}

class _FailingLocalModels implements LocalModels {
  @override
  Future<List<ModelInfo>> list() async =>
      throw const FileSystemException('cannot list');
}
