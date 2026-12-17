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
  test('models are the built-in ones when nothing was added', () async {
    final catalog = ModelCatalog(file: MemoryAddedModelsFile());
    await catalog.load();
    expect(catalog.models, modelCatalog);
    expect(catalog.isAdded(modelCatalog[0]), isFalse);
  });

  test('an added model comes last, is found, and is saved', () async {
    final file = MemoryAddedModelsFile();
    final catalog = ModelCatalog(file: file);
    await catalog.load();
    var notified = 0;
    catalog.addListener(() => notified++);
    await catalog.add(_added);

    expect(notified, greaterThan(0));
    expect(catalog.models.length, modelCatalog.length + 1);
    expect(catalog.models.last, _added);
    expect(catalog.byId(_added.id), _added);
    expect(catalog.label(_added.id), _added.label);
    expect(catalog.isAdded(_added), isTrue);

    final again = ModelCatalog(file: file);
    await again.load();
    expect(again.models.length, modelCatalog.length + 1);
    _expectSameFields(again.models.last, _added);
    expect(again.isAdded(again.models.last), isTrue);
    expect(again.label(_added.id), _added.label);
  });

  test('add ignores a model whose uri differs from a known one only in case',
      () async {
    final catalog = ModelCatalog(file: MemoryAddedModelsFile());
    await catalog.load();
    final known = modelCatalog[0];
    await catalog.add(
      ModelInfo(
        id: known.uri.toLowerCase(),
        label: 'again',
        uri: known.uri.toLowerCase(),
        approxMb: known.approxMb,
      ),
    );
    expect(catalog.models, modelCatalog);
  });

  test('hasUri finds built-in and added models, ignoring case', () async {
    final catalog = ModelCatalog(file: MemoryAddedModelsFile());
    expect(catalog.hasUri(modelCatalog[0].uri.toUpperCase()), isTrue);
    expect(catalog.hasUri(_added.uri), isFalse);
    await catalog.add(_added);
    expect(catalog.hasUri(_added.uri.toLowerCase()), isTrue);
  });

  for (final (link, known) in [
    ('hf://unsloth/Qwen3.5-0.8B-GGUF/Qwen3.5-0.8B-Q4_K_M.gguf', true),
    ('HF://UNSLOTH/qwen3.5-0.8b-gguf/qwen3.5-0.8b-q4_k_m.GGUF', true),
    ('hf://unsloth/Qwen3.5-0.8B-GGUF@other/Qwen3.5-0.8B-Q4_K_M.gguf', true),
    ('hf://unsloth/Qwen3.5-0.8B-GGUF/Qwen3.5-0.8B-Q8_0.gguf', false),
    ('hf://unsloth/Qwen3.5-0.8B-GGUF/@x/Qwen3.5-0.8B-Q4_K_M.gguf', false),
  ]) {
    test('hasUri, whatever the commit: $link is '
        '${known ? 'built in' : 'unknown'}', () {
      final catalog = ModelCatalog(file: MemoryAddedModelsFile());
      expect(catalog.hasUri(link), known);
    });
  }

  test('remove drops an added model and saves that', () async {
    final file = MemoryAddedModelsFile();
    final catalog = ModelCatalog(file: file);
    await catalog.load();
    await catalog.add(_added);
    await catalog.remove(_added);

    expect(catalog.models, modelCatalog);
    expect(catalog.byId(_added.id), isNull);
    expect(catalog.label(_added.id), _added.id);

    final again = ModelCatalog(file: file);
    await again.load();
    expect(again.models, modelCatalog);
  });

  test('label names built-in bots, models, the human and unknown ids', () {
    final catalog = ModelCatalog(file: MemoryAddedModelsFile());
    expect(catalog.label('human'), 'You');
    expect(catalog.label('greedy'), 'Greedy bot');
    expect(catalog.label(modelCatalog[0].id), modelCatalog[0].label);
    expect(catalog.label('gone-model'), 'gone-model');
    expect(catalog.byId(modelCatalog[1].id), modelCatalog[1]);
  });

  for (final text in [null, '', 'not json']) {
    test('load with ${text == null ? 'no file' : "'$text'"} gives the '
        'built-in models', () async {
      final catalog = ModelCatalog(file: MemoryAddedModelsFile(text));
      await catalog.load();
      expect(catalog.models, modelCatalog);
    });
  }

  test('load with a file that cannot be read gives the built-in models', () async {
    final catalog = ModelCatalog(file: UnreadableAddedModelsFile());
    await catalog.load();
    expect(catalog.models, modelCatalog);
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
      expect(opponentDetail(greedyBot, AnswerMode.score), greedyBot.detail);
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
        local: MemoryLocalModels([_local]),
      );
      await catalog.load();
      await catalog.add(_added);
      expect(catalog.models, [...modelCatalog, _added, _local]);
      expect(catalog.byId(_local.id), _local);
      expect(catalog.label(_local.id), _local.label);
      expect(catalog.isAdded(_local), isFalse);
    });

    test('are read again on loadLocal, and a removed one is gone', () async {
      final folder = MemoryLocalModels([_local]);
      final catalog = ModelCatalog(
        file: MemoryAddedModelsFile(),
        local: folder,
      );
      await catalog.load();
      var notified = 0;
      catalog.addListener(() => notified++);

      folder.models = [];
      await catalog.loadLocal();

      expect(notified, greaterThan(0));
      expect(catalog.models, modelCatalog);
      expect(catalog.label(_local.id), _local.id);
    });

    test('a folder that fails to list gives none', () async {
      final catalog = ModelCatalog(
        file: MemoryAddedModelsFile(),
        local: _FailingLocalModels(),
      );
      await catalog.load();
      expect(catalog.models, modelCatalog);
    });

    test('none without a folder', () async {
      final catalog = ModelCatalog(file: MemoryAddedModelsFile());
      await catalog.loadLocal();
      expect(catalog.models, modelCatalog);
    });
  });
}

class _FailingLocalModels implements LocalModels {
  @override
  Future<List<ModelInfo>> list() async =>
      throw const FileSystemException('cannot list');
}
