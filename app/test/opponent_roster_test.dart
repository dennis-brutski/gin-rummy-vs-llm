import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/models/opponent.dart';
import 'package:gin_app/src/models/opponent_roster.dart';

import 'support/memory_added_models_file.dart';

void main() {
  test('the bots, then every catalog model marked installed or not', () async {
    const added = ModelInfo(
      id: 'hf://someone/Tiny-GGUF/Tiny.gguf',
      label: 'Tiny',
      uri: 'hf://someone/Tiny-GGUF/Tiny.gguf',
      approxMb: 100,
    );
    final catalog = builtInCatalog();
    await catalog.add(added);
    expect(opponentRoster(catalog, {modelCatalog[1].id, added.id}), [
      for (final b in builtInBots) (opponent: b, installed: true),
      (opponent: modelCatalog[0], installed: false),
      (opponent: modelCatalog[1], installed: true),
      (opponent: added, installed: true),
    ]);
  });

  test('an installed model that is not in the catalog is left out', () {
    final roster = opponentRoster(builtInCatalog(), {'gone'});
    expect([
      for (final o in roster)
        if (o.installed) o.opponent,
    ], builtInBots);
  });

  test('every bot and catalog model has a description', () {
    for (final o in [...builtInBots, ...modelCatalog]) {
      expect(o.description, isNotEmpty, reason: o.id);
      expect(o.description, isNot('Added by you'), reason: o.id);
    }
  });

  test('the bots climb the levels; models have none', () {
    expect([for (final b in builtInBots) b.level], [
      Level.easy,
      Level.medium,
      Level.hard,
      Level.hardest,
      Level.hardest,
    ]);
    expect([for (final b in builtInBots) b.level.label], [
      'Easy',
      'Medium',
      'Hard',
      'Hardest',
      'Hardest',
    ]);
    for (final m in modelCatalog) {
      expect(m.level, isNull, reason: m.id);
    }
  });

  test('a model the user added is described as added by you', () {
    final added = ModelInfo.fromJson(const {
      'id': 'hf://someone/Tiny-GGUF/Tiny.gguf',
      'label': 'Tiny',
      'uri': 'hf://someone/Tiny-GGUF/Tiny.gguf',
      'approxMb': 100,
    });
    expect(added.description, 'Added by you');
  });

  test('the Neural bots come last, after Teacher', () {
    expect([for (final b in builtInBots) b.id], [
      'greedy',
      'careful',
      'teacher',
      'neural',
      'neural-search',
    ]);
    expect(builtInBots[2].detail, 'Built in · up to 10 s a move');
    expect(builtInBots[3].label, 'Neural bot');
    expect(builtInBots[3].detail, 'Built in · instant');
    expect(builtInBots[4].label, 'Thinking Neural bot');
    expect(builtInBots[4].detail, 'Built in · can think for a minute');
  });

  test('only the Thinking Neural bot is called the strongest', () {
    expect([
      for (final b in builtInBots)
        if (b.description.toLowerCase().contains('strongest')) b.id,
    ], ['neural-search']);
  });
}
