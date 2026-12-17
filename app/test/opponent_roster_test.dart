import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/model_catalog.dart';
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
}
