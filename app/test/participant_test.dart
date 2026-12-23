import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/models/participant.dart';
import 'package:gin_llm/gin_llm.dart' show AnswerMode;

import 'support/memory_added_models_file.dart';

const _added = ModelInfo(
  id: 'hf://someone/Tiny-GGUF/Tiny.gguf',
  label: 'Tiny',
  uri: 'hf://someone/Tiny-GGUF/Tiny.gguf',
  approxMb: 100,
  mode: AnswerMode.score,
);

void main() {
  /// Expects every field of [p].
  void check(
    Participant p, {
    required String id,
    required String label,
    required String logType,
    required String logName,
    bool isHuman = false,
    bool givesReasons = false,
  }) {
    expect(p.id, id);
    expect(p.label, label, reason: id);
    expect(p.logType, logType, reason: id);
    expect(p.logName, logName, reason: id);
    expect(p.isHuman, isHuman, reason: id);
    expect(p.givesReasons, givesReasons, reason: id);
  }

  test('the human', () {
    final catalog = builtInCatalog();
    for (final p in [Participant.human, Participant.fromId('human', catalog)]) {
      check(
        p,
        id: 'human',
        label: 'You',
        logType: 'human',
        logName: 'You',
        isHuman: true,
      );
    }
  });

  test('each built-in bot is logged by its label', () {
    final catalog = builtInCatalog();
    for (final (id, label) in [
      ('greedy', 'Greedy bot'),
      ('careful', 'Careful bot'),
      ('teacher', 'Teacher bot'),
      ('neural', 'Neural bot'),
      ('neural-search', 'Thinking Neural bot'),
    ]) {
      for (final p in [
        Participant.of(botById(id)!),
        Participant.fromId(id, catalog),
      ]) {
        check(p, id: id, label: label, logType: 'bot', logName: label);
      }
    }
    expect(builtInBots, hasLength(5));
  });

  test('a built-in and an added model are logged by their id', () async {
    final catalog = builtInCatalog();
    await catalog.add(_added);
    for (final m in [modelCatalog.first, _added]) {
      for (final p in [Participant.of(m), Participant.fromId(m.id, catalog)]) {
        check(
          p,
          id: m.id,
          label: m.label,
          logType: 'local_llm',
          logName: m.id,
          givesReasons: true,
        );
      }
    }
  });

  test('an id that is no bot and not in the catalog shows as the id', () {
    check(
      Participant.fromId('gone-model', builtInCatalog()),
      id: 'gone-model',
      label: 'gone-model',
      logType: 'local_llm',
      logName: 'gone-model',
      givesReasons: true,
    );
  });

  test('only a known model plays without reasons, as its mode says', () {
    final catalog = builtInCatalog();
    bool without(Participant p, AnswerMode mode) => p.playsWithoutReasons(mode);
    expect(without(Participant.of(_added), AnswerMode.jsonReason), isTrue);
    const follows = ModelInfo(id: 'm', label: 'M', uri: 'u', approxMb: 1);
    expect(without(Participant.of(follows), AnswerMode.score), isTrue);
    expect(without(Participant.of(follows), AnswerMode.jsonReason), isFalse);
    for (final id in ['human', 'greedy', 'gone-model']) {
      expect(
        without(Participant.fromId(id, catalog), AnswerMode.score),
        isFalse,
        reason: id,
      );
    }
  });
}
