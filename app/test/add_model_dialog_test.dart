import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/hugging_face.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/models/model_downloads.dart';
import 'package:gin_app/src/ui/models_screen.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_device_services.dart';
import 'support/fake_model_store.dart';
import 'support/memory_added_models_file.dart';
import 'support/phone_view.dart';

/// A [HuggingFace] with fixed answers, or [error] thrown by every call.
class FakeHuggingFace implements HuggingFace {
  FakeHuggingFace({this.files = const [], this.json, this.error});

  final List<RepoFile> files;
  final String? json;
  final Object? error;

  @override
  Future<List<RepoFile>> ggufFiles(String owner, String repo) async {
    if (error case final e?) throw e;
    return files;
  }

  @override
  Future<String?> ginRummyJson(String owner, String repo) async {
    if (error case final e?) throw e;
    return json;
  }
}

const _repo = 'https://huggingface.co/someone/gin-0.8b';
const _validJson =
    '{"name": "Gin 0.8B", "file": "gin-0.8b-Q4_K_M.gguf", '
    '"answer": "score", "rules": false, "prompt": "v2"}';

class _Screen {
  _Screen(this.store, this.catalog, this.downloads);

  final FakeModelStore store;
  final ModelCatalog catalog;
  final ModelDownloads downloads;
}

Future<_Screen> _pump(
  WidgetTester tester,
  HuggingFace hf,
  FakeDeviceServices device, {
  ModelCatalog? catalog,
}) async {
  setPhoneView(tester);
  final store = FakeModelStore();
  final c = catalog ?? builtInCatalog();
  final downloads = ModelDownloads(store: store, catalog: c, device: device);
  await downloads.refresh();
  await pumpThemed(
    tester,
    ModelsScreen(downloads: downloads, catalog: c, hf: hf),
  );
  await tester.pumpAndSettle();
  return _Screen(store, c, downloads);
}

/// Opens the dialog and pastes [link].
Future<void> _paste(WidgetTester tester, String link) async {
  await tester.scrollUntilVisible(
    find.text('+ Add from Hugging Face'),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.tap(find.text('+ Add from Hugging Face'));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    ),
    link,
  );
  await tester.pumpAndSettle();
}

Finder _inDialog(Finder f) =>
    find.descendant(of: find.byType(AlertDialog), matching: f);

Finder get _downloadButton =>
    _inDialog(find.widgetWithText(FilledButton, 'Download'));

bool _enabled(WidgetTester tester) =>
    tester.widget<FilledButton>(_downloadButton).onPressed != null;

Future<void> _tapIn(WidgetTester tester, String text) async {
  final f = _inDialog(find.text(text));
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

/// Expects every word of the choice [label] to lie within its text's box, and
/// that box within its chip and the dialog: nothing is cut off.
void _expectWhole(WidgetTester tester, String label) {
  final text = _inDialog(find.text(label));
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: text, matching: find.byType(RichText)),
  );
  expect(paragraph.didExceedMaxLines, isFalse);
  for (final word in RegExp(r'\S+').allMatches(label)) {
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: word.start, extentOffset: word.end),
    );
    expect(boxes, isNotEmpty, reason: word[0]);
    for (final box in boxes) {
      expect(box.left, greaterThanOrEqualTo(0), reason: word[0]);
      expect(
        box.right,
        lessThanOrEqualTo(paragraph.size.width + 0.5),
        reason: word[0],
      );
      expect(
        box.bottom,
        lessThanOrEqualTo(paragraph.size.height + 0.5),
        reason: word[0],
      );
    }
  }
  final shown = tester.getRect(text);
  final chip = tester.getRect(
    find.ancestor(of: text, matching: find.byType(ChoiceChip)),
  );
  final dialog = tester.getRect(_inDialog(find.byType(SingleChildScrollView)));
  expect(chip.expandToInclude(shown), chip);
  expect(chip.left, greaterThanOrEqualTo(dialog.left));
  expect(chip.right, lessThanOrEqualTo(dialog.right));
}

/// Taps Download; the new row's progress never settles, so frames are
/// pumped for the dialog to close.
Future<void> _download(WidgetTester tester) async {
  await tester.tap(_downloadButton);
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  late FakeDeviceServices device;
  setUp(() => device = FakeDeviceServices());
  tearDown(() => device.dispose());

  testWidgets('with gin-rummy.json: name, size and one tap to download', (
    tester,
  ) async {
    final s = await _pump(
      tester,
      FakeHuggingFace(
        files: [(path: 'gin-0.8b-Q4_K_M.gguf', bytes: 530000000)],
        json: _validJson,
      ),
      device,
    );
    await _paste(tester, _repo);

    expect(_inDialog(find.text('✓ gin-rummy.json found')), findsOneWidget);
    expect(_inDialog(find.text('Gin 0.8B')), findsOneWidget);
    expect(_inDialog(find.text('~530 MB')), findsOneWidget);
    expect(_inDialog(find.text('How it answers')), findsNothing);
    expect(_enabled(tester), isTrue);

    await _download(tester);

    expect(find.byType(AlertDialog), findsNothing);
    const uri = 'hf://someone/gin-0.8b/gin-0.8b-Q4_K_M.gguf';
    final m = s.catalog.models.last;
    expect(m.id, uri);
    expect(m.uri, uri);
    expect(m.label, 'Gin 0.8B');
    expect(m.approxMb, 530);
    expect(m.mode, AnswerMode.score);
    expect(m.withRules, isFalse);
    expect(s.catalog.isAdded(m), isTrue);
    expect(s.store.downloads, [uri]);
    expect(find.text('Downloading 0%'), findsOneWidget);
  });

  testWidgets('without gin-rummy.json and one .gguf: preselected defaults', (
    tester,
  ) async {
    final s = await _pump(
      tester,
      FakeHuggingFace(files: [(path: 'Tiny-Q4_K_M.gguf', bytes: 120400000)]),
      device,
    );
    await _paste(tester, _repo);

    expect(_inDialog(find.text('✓ gin-rummy.json found')), findsNothing);
    expect(_inDialog(find.text('How it answers')), findsOneWidget);
    expect(_inDialog(find.text('Rules in the prompt')), findsOneWidget);
    final file = tester.widget<ChoiceChip>(
      _inDialog(find.widgetWithText(ChoiceChip, 'Tiny-Q4_K_M.gguf · ~120 MB')),
    );
    expect(file.selected, isTrue);
    expect(
      tester
          .widget<ChoiceChip>(
            _inDialog(find.widgetWithText(ChoiceChip, 'App setting')),
          )
          .selected,
      isTrue,
    );
    expect(
      tester
          .widget<ChoiceChip>(_inDialog(find.widgetWithText(ChoiceChip, 'Yes')))
          .selected,
      isTrue,
    );
    expect(_enabled(tester), isTrue);

    await _download(tester);

    final m = s.catalog.models.last;
    expect(m.id, 'hf://someone/gin-0.8b/Tiny-Q4_K_M.gguf');
    expect(m.label, 'Tiny-Q4_K_M');
    expect(m.approxMb, 120);
    expect(m.mode, isNull);
    expect(m.withRules, isTrue);
    expect(s.store.downloads, [m.id]);
  });

  testWidgets('the choices change the added model', (tester) async {
    final s = await _pump(
      tester,
      FakeHuggingFace(files: [(path: 'Tiny.gguf', bytes: 1000000)]),
      device,
    );
    await _paste(tester, _repo);

    await _tapIn(tester, 'Writes the move and a reason');
    await _tapIn(tester, 'No');
    await _download(tester);

    final m = s.catalog.models.last;
    expect(m.mode, AnswerMode.jsonReason);
    expect(m.withRules, isFalse);
  });

  testWidgets('two .gguf files: Download waits for a pick', (tester) async {
    final s = await _pump(
      tester,
      FakeHuggingFace(
        files: [(path: 'a.gguf', bytes: 1000000), (path: 'b.gguf', bytes: 2000000)],
      ),
      device,
    );
    await _paste(tester, _repo);

    expect(_enabled(tester), isFalse);
    await _tapIn(tester, 'b.gguf · ~2 MB');
    expect(_enabled(tester), isTrue);

    await _download(tester);
    expect(s.catalog.models.last.id, 'hf://someone/gin-0.8b/b.gguf');
  });

  testWidgets('a long file name and its size are shown whole', (tester) async {
    const long =
        'Some-Very-Long-Model-Name-12B-Instruct-2512-Abliterated-Uncensored'
        '-imatrix-Q4_K_M.gguf';
    await _pump(
      tester,
      FakeHuggingFace(
        files: [(path: long, bytes: 7300000000), (path: 'b.gguf', bytes: 1000000)],
      ),
      device,
    );
    await _paste(tester, _repo);

    const label = '$long · ~7300 MB';
    _expectWhole(tester, label);
    // The check mark of the selected choice leaves less room.
    await _tapIn(tester, label);
    expect(_enabled(tester), isTrue);
    _expectWhole(tester, label);
  });

  testWidgets('a file link preselects its file', (tester) async {
    await _pump(
      tester,
      FakeHuggingFace(
        files: [(path: 'a.gguf', bytes: 1000000), (path: 'b.gguf', bytes: 2000000)],
      ),
      device,
    );
    await _paste(tester, '$_repo/blob/main/b.gguf');

    expect(
      tester
          .widget<ChoiceChip>(
            _inDialog(find.widgetWithText(ChoiceChip, 'b.gguf · ~2 MB')),
          )
          .selected,
      isTrue,
    );
    expect(_enabled(tester), isTrue);
  });

  testWidgets('a broken gin-rummy.json shows its error and the choices', (
    tester,
  ) async {
    await _pump(
      tester,
      FakeHuggingFace(files: [(path: 'a.gguf', bytes: 1000000)], json: '{'),
      device,
    );
    await _paste(tester, _repo);

    expect(_inDialog(find.text('gin-rummy.json is not valid JSON')), findsOneWidget);
    expect(_inDialog(find.text('How it answers')), findsOneWidget);
    expect(_enabled(tester), isTrue);
  });

  testWidgets('gin-rummy.json naming a file the repo lacks is an error', (
    tester,
  ) async {
    await _pump(
      tester,
      FakeHuggingFace(
        files: [(path: 'a.gguf', bytes: 1000000)],
        json: '{"file": "missing.gguf"}',
      ),
      device,
    );
    await _paste(tester, _repo);

    expect(
      _inDialog(find.text('gin-rummy.json names missing.gguf, not in this repo')),
      findsOneWidget,
    );
    expect(_inDialog(find.text('How it answers')), findsOneWidget);
  });

  testWidgets('another prompt version warns, and Download still works', (
    tester,
  ) async {
    final s = await _pump(
      tester,
      FakeHuggingFace(
        files: [(path: 'gin.gguf', bytes: 1000000)],
        json: '{"file": "gin.gguf", "prompt": "v1"}',
      ),
      device,
    );
    await _paste(tester, _repo);

    expect(
      _inDialog(
        find.text('Trained on prompt v1; this app uses $promptVersion'),
      ),
      findsOneWidget,
    );
    expect(_enabled(tester), isTrue);
    await _download(tester);
    expect(s.catalog.models.last.label, 'gin');
  });

  testWidgets('not a Hugging Face link', (tester) async {
    await _pump(tester, FakeHuggingFace(), device);
    await _paste(tester, 'https://example.com/x');

    expect(_inDialog(find.text('Not a Hugging Face model link')), findsOneWidget);
    expect(_enabled(tester), isFalse);
  });

  testWidgets('a link to an added model is already in your models', (
    tester,
  ) async {
    const added = ModelInfo(
      id: 'hf://someone/gin-0.8b/gin.gguf',
      label: 'gin',
      uri: 'hf://someone/gin-0.8b/gin.gguf',
      approxMb: 1,
    );
    final catalog = builtInCatalog();
    await catalog.add(added);
    await _pump(
      tester,
      FakeHuggingFace(files: [(path: 'gin.gguf', bytes: 1000000)]),
      device,
      catalog: catalog,
    );
    await _paste(tester, 'hf://someone/gin-0.8b/gin.gguf');

    expect(_inDialog(find.text('Already in your models')), findsOneWidget);
    expect(_enabled(tester), isFalse);
  });

  for (final (name, path) in [
    ('repo', ''),
    ('file', '/blob/main/gin-rummy-qwen3.5-0.8b-Q4_K_M.gguf'),
  ]) {
    testWidgets("the $name link of the app's own model is already in your "
        'models', (tester) async {
      await _pump(
        tester,
        FakeHuggingFace(
          files: [
            (path: 'gin-rummy-qwen3.5-0.8b-Q4_K_M.gguf', bytes: 535000000),
          ],
          json: '{"name": "Gin Rummy 0.8B", '
              '"file": "gin-rummy-qwen3.5-0.8b-Q4_K_M.gguf", '
              '"answer": "score", "rules": false}',
        ),
        device,
        catalog: ModelCatalog(file: MemoryAddedModelsFile()),
      );
      await _paste(
        tester,
        'https://huggingface.co/dennis-brutski/gin-rummy-qwen3.5-0.8b-gguf'
        '$path',
      );

      expect(_inDialog(find.text('Already in your models')), findsOneWidget);
      expect(_enabled(tester), isFalse);
    });
  }

  for (final (name, error, message) in [
    (
      'HuggingFaceException',
      const HuggingFaceException('No connection to Hugging Face'),
      'No connection to Hugging Face',
    ),
    (
      'TimeoutException',
      TimeoutException('Hugging Face did not answer in time'),
      'Hugging Face did not answer in time',
    ),
  ]) {
    testWidgets('$name: its message, and the dialog stays open', (
      tester,
    ) async {
      await _pump(tester, FakeHuggingFace(error: error), device);
      await _paste(tester, _repo);

      expect(_inDialog(find.text(message)), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(_enabled(tester), isFalse);
    });
  }

  testWidgets('a TimeoutException without a message still says so', (
    tester,
  ) async {
    await _pump(tester, FakeHuggingFace(error: TimeoutException(null)), device);
    await _paste(tester, _repo);

    expect(
      _inDialog(find.text('Hugging Face did not answer in time')),
      findsOneWidget,
    );
  });

  testWidgets('a TimeoutException from Future.timeout says so in plain words', (
    tester,
  ) async {
    await _pump(
      tester,
      FakeHuggingFace(error: TimeoutException('Future not completed')),
      device,
    );
    await _paste(tester, _repo);

    expect(
      _inDialog(find.text('Hugging Face did not answer in time')),
      findsOneWidget,
    );
    expect(_inDialog(find.text('Future not completed')), findsNothing);
  });

  testWidgets('picking a file already added keeps the other choices', (
    tester,
  ) async {
    const added = ModelInfo(
      id: 'hf://someone/gin-0.8b/a.gguf',
      label: 'a',
      uri: 'hf://someone/gin-0.8b/a.gguf',
      approxMb: 1,
    );
    final catalog = builtInCatalog();
    await catalog.add(added);
    final s = await _pump(
      tester,
      FakeHuggingFace(
        files: [(path: 'a.gguf', bytes: 1000000), (path: 'b.gguf', bytes: 2000000)],
      ),
      device,
      catalog: catalog,
    );
    await _paste(tester, _repo);

    await _tapIn(tester, 'a.gguf · ~1 MB');
    expect(_inDialog(find.text('Already in your models')), findsOneWidget);
    expect(_enabled(tester), isFalse);

    await _tapIn(tester, 'b.gguf · ~2 MB');
    expect(_inDialog(find.text('Already in your models')), findsNothing);
    expect(_enabled(tester), isTrue);
    await _download(tester);
    expect(s.catalog.models.last.id, 'hf://someone/gin-0.8b/b.gguf');
  });

  testWidgets('gin-rummy.json naming an added file offers the other files', (
    tester,
  ) async {
    const added = ModelInfo(
      id: 'hf://someone/gin-0.8b/gin-0.8b-Q4_K_M.gguf',
      label: 'Gin 0.8B',
      uri: 'hf://someone/gin-0.8b/gin-0.8b-Q4_K_M.gguf',
      approxMb: 530,
    );
    final catalog = builtInCatalog();
    await catalog.add(added);
    final s = await _pump(
      tester,
      FakeHuggingFace(
        files: [
          (path: 'gin-0.8b-Q4_K_M.gguf', bytes: 530000000),
          (path: 'gin-0.8b-Q8_0.gguf', bytes: 900000000),
        ],
        json: _validJson,
      ),
      device,
      catalog: catalog,
    );
    await _paste(tester, _repo);

    expect(_inDialog(find.text('Already in your models')), findsOneWidget);
    expect(_enabled(tester), isFalse);

    await _tapIn(tester, 'gin-0.8b-Q8_0.gguf · ~900 MB');
    expect(_enabled(tester), isTrue);
    await _download(tester);
    expect(s.catalog.models.last.id, 'hf://someone/gin-0.8b/gin-0.8b-Q8_0.gguf');
  });

  group('gin-rummy.json for prompt v1 naming an added file', () {
    const warning = 'Trained on prompt v1; this app uses $promptVersion';

    Future<_Screen> pump(WidgetTester tester) async {
      final catalog = builtInCatalog();
      await catalog.add(
        const ModelInfo(
          id: 'hf://someone/gin-0.8b/a.gguf',
          label: 'Gin',
          uri: 'hf://someone/gin-0.8b/a.gguf',
          approxMb: 1,
        ),
      );
      return _pump(
        tester,
        FakeHuggingFace(
          files: [
            (path: 'a.gguf', bytes: 1000000),
            (path: 'b.gguf', bytes: 2000000),
          ],
          json:
              '{"name": "Gin", "file": "a.gguf", "answer": "score", '
              '"rules": false, "prompt": "v1"}',
        ),
        device,
        catalog: catalog,
      );
    }

    void expectAddedB(_Screen s) {
      final m = s.catalog.models.last;
      expect(m.id, 'hf://someone/gin-0.8b/b.gguf');
      // Not the name the added file already has.
      expect(m.label, 'b');
      expect(m.mode, AnswerMode.score);
      expect(m.withRules, isFalse);
    }

    testWidgets('a link to another file shows its settings and warns', (
      tester,
    ) async {
      final s = await pump(tester);
      await _paste(tester, '$_repo/blob/main/b.gguf');

      expect(_inDialog(find.text('✓ gin-rummy.json found')), findsOneWidget);
      expect(_inDialog(find.text('~2 MB')), findsOneWidget);
      expect(_inDialog(find.text(warning)), findsOneWidget);
      expect(_inDialog(find.text('How it answers')), findsNothing);
      await _download(tester);
      expectAddedB(s);
    });

    testWidgets('picking another file warns too', (tester) async {
      final s = await pump(tester);
      await _paste(tester, _repo);
      expect(_inDialog(find.text('Already in your models')), findsOneWidget);

      await _tapIn(tester, 'b.gguf · ~2 MB');
      expect(_inDialog(find.text('✓ gin-rummy.json found')), findsOneWidget);
      expect(_inDialog(find.text(warning)), findsOneWidget);
      expect(_inDialog(find.text('a.gguf · ~1 MB')), findsOneWidget);
      await _download(tester);
      expectAddedB(s);
    });
  });

  testWidgets('a new installation gets its first added model by a link', (
    tester,
  ) async {
    final s = await _pump(
      tester,
      FakeHuggingFace(
        files: [(path: 'gin-0.8b-Q4_K_M.gguf', bytes: 530000000)],
        json: _validJson,
      ),
      device,
      catalog: ModelCatalog(file: MemoryAddedModelsFile()),
    );
    await _paste(tester, _repo);
    await _download(tester);

    final model = s.catalog.models.last;
    expect(s.catalog.models, [...modelCatalog, model]);
    expect(model.label, 'Gin 0.8B');
    expect(s.store.downloads, [model.id]);
    expect(find.text('Your models'), findsOneWidget);
    expect(find.text('Gin 0.8B'), findsOneWidget);
  });

  testWidgets('owner and repo match a known model whatever their case', (
    tester,
  ) async {
    await _pump(
      tester,
      FakeHuggingFace(
        files: [(path: 'Terse-0.8B-Q4_K_M.gguf', bytes: 530000000)],
      ),
      device,
    );
    await _paste(tester, 'huggingface.co/Tester/terse-0.8b-gguf');

    expect(_inDialog(find.text('Already in your models')), findsOneWidget);
    expect(_enabled(tester), isFalse);
  });

  testWidgets('a file link to a known model in other case is known', (
    tester,
  ) async {
    await _pump(tester, FakeHuggingFace(), device);
    await _paste(tester, 'hf://TESTER/terse-0.8b-gguf/Terse-0.8B-Q4_K_M.gguf');

    expect(_inDialog(find.text('Already in your models')), findsOneWidget);
    expect(_enabled(tester), isFalse);
  });

  group('the warning to trust the publisher', () {
    final warning = _inDialog(
      find.text(
        'Only add models from publishers you trust. A harmful file could '
        'misuse this app.',
      ),
    );
    const twoFiles = [
      (path: 'gin-0.8b-Q4_K_M.gguf', bytes: 530000000),
      (path: 'gin-0.8b-Q8_0.gguf', bytes: 900000000),
    ];

    testWidgets('shows above the buttons with gin-rummy.json', (tester) async {
      await _pump(
        tester,
        FakeHuggingFace(files: twoFiles, json: _validJson),
        device,
      );
      await _paste(tester, _repo);

      expect(_enabled(tester), isTrue);
      expect(warning, findsOneWidget);
      expect(
        tester.getBottomLeft(warning).dy,
        lessThanOrEqualTo(tester.getTopLeft(_downloadButton).dy),
      );
    });

    testWidgets('without gin-rummy.json, shows once a file is picked', (
      tester,
    ) async {
      await _pump(tester, FakeHuggingFace(files: twoFiles), device);
      await _paste(tester, _repo);
      expect(_enabled(tester), isFalse);
      expect(warning, findsNothing);

      await _tapIn(tester, 'gin-0.8b-Q8_0.gguf · ~900 MB');
      expect(_enabled(tester), isTrue);
      expect(warning, findsOneWidget);
    });

    testWidgets('does not show while the link is empty or wrong', (
      tester,
    ) async {
      await _pump(
        tester,
        FakeHuggingFace(files: twoFiles, json: _validJson),
        device,
      );
      await _paste(tester, _repo);
      expect(warning, findsOneWidget);

      for (final link in ['', 'https://example.com/x']) {
        await tester.enterText(_inDialog(find.byType(TextField)), link);
        await tester.pumpAndSettle();
        expect(warning, findsNothing, reason: "'$link'");
      }
    });

    for (final (name, json) in [('with', _validJson), ('without', null)]) {
      for (final keyboard in [0.0, 260.0]) {
        testWidgets('fits a small phone with large text $name gin-rummy.json, '
            'keyboard $keyboard high', (tester) async {
          await _pump(
            tester,
            FakeHuggingFace(files: [twoFiles.first], json: json),
            device,
          );
          tester.view.physicalSize = const Size(360, 640);
          tester.platformDispatcher.textScaleFactorTestValue = 1.3;
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          await tester.pumpAndSettle();
          await _paste(tester, _repo);
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          // The keyboard leaves too little room to show it without scrolling.
          if (keyboard > 0) {
            await Scrollable.ensureVisible(
              tester.element(warning),
              alignment: 0.5,
            );
          }
          await tester.pumpAndSettle();
          expect(warning.hitTestable(), findsOneWidget);
          expect(_downloadButton.hitTestable(), findsOneWidget);
        });
      }
    }
  });

  testWidgets('Cancel closes the dialog and adds nothing', (tester) async {
    final s = await _pump(
      tester,
      FakeHuggingFace(files: [(path: 'a.gguf', bytes: 1000000)]),
      device,
    );
    await _paste(tester, _repo);
    await _tapIn(tester, 'Cancel');

    expect(find.byType(AlertDialog), findsNothing);
    expect(s.catalog.models, testModels);
    expect(s.store.downloads, isEmpty);
  });
}
