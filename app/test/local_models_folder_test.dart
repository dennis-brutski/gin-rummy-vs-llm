import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/device/local_models_folder.dart';
import 'package:gin_llm/gin_llm.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('gin_local_models'));
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  File write(String name, int bytes) =>
      File('${dir.path}/$name')..writeAsBytesSync(List.filled(bytes, 0));

  test('lists each .gguf file as a model, by file name', () async {
    write('b-model.gguf', 10);
    write('a-model.gguf', 10);
    write('notes.txt', 10);
    Directory('${dir.path}/sub.gguf').createSync();

    final models = await FolderLocalModels(() async => dir).list();

    expect([for (final m in models) m.id], [
      'local:a-model.gguf',
      'local:b-model.gguf',
    ]);
  });

  test('a model has the file name as label, its path and size, and plays '
      'in score mode without the rules text', () async {
    final f = write('c100k-Q4_K_M.gguf', 3 * 1024 * 1024 + 1);

    final [m] = await FolderLocalModels(() async => dir).list();

    expect(m.id, 'local:c100k-Q4_K_M.gguf');
    expect(m.label, 'c100k-Q4_K_M');
    expect(m.uri, f.absolute.path);
    expect(m.approxMb, 3);
    expect(m.mode, AnswerMode.score);
    expect(m.withRules, isFalse);
    expect(m.isLocal, isTrue);
  });

  test('a file under one megabyte counts as one', () async {
    write('tiny.gguf', 10);
    final [m] = await FolderLocalModels(() async => dir).list();
    expect(m.approxMb, 1);
  });

  test('a missing folder gives no models', () async {
    dir.deleteSync(recursive: true);
    expect(await FolderLocalModels(() async => dir).list(), isEmpty);
  });

  test('no folder at all gives no models', () async {
    expect(await FolderLocalModels(() async => null).list(), isEmpty);
  });

  test('a folder that cannot be found gives no models', () async {
    final models = await FolderLocalModels(
      () async => throw UnsupportedError('no external storage'),
    ).list();
    expect(models, isEmpty);
  });
}
