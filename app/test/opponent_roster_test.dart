import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/models/model_downloads.dart';
import 'package:gin_app/src/models/opponent.dart';
import 'package:gin_app/src/models/opponent_roster.dart';
import 'package:gin_llm/gin_llm.dart' show AnswerMode;

import 'support/fake_device_services.dart';
import 'support/fake_model_store.dart';
import 'support/memory_added_models_file.dart';

void main() {
  group('the roster', () {
    const added = ModelInfo(
      id: 'hf://someone/Tiny-GGUF/Tiny.gguf',
      label: 'Tiny',
      uri: 'hf://someone/Tiny-GGUF/Tiny.gguf',
      approxMb: 100,
    );
    final first = modelCatalog[0];
    final second = modelCatalog[1];
    late ModelCatalog catalog;
    late ModelDownloads downloads;
    late FakeModelStore store;
    late AnswerMode mode;

    /// The roster with the models [installed] on the phone.
    Future<OpponentRoster> roster(Set<String> installed) async {
      final device = FakeDeviceServices();
      addTearDown(device.dispose);
      catalog = builtInCatalog();
      await catalog.add(added);
      store = FakeModelStore(installed: installed);
      downloads = ModelDownloads(
        store: store,
        catalog: catalog,
        device: device,
      );
      await downloads.refresh();
      mode = AnswerMode.jsonReason;
      return OpponentRoster(
        downloads: downloads,
        catalog: catalog,
        mode: () => mode,
      );
    }

    test('has the bots, and every catalog model installed or not', () async {
      final r = await roster({second.id, added.id});
      expect(r.bots, builtInBots);
      expect(r.models, [
        (model: first, installed: false),
        for (final m in modelCatalog.skip(1))
          (model: m, installed: m.id == second.id),
        (model: added, installed: true),
      ]);
      expect(r.installedModels, [second, added]);
    });

    test('the bots and the installed models can play now', () async {
      final r = await roster({second.id});
      for (final o in [...builtInBots, second]) {
        expect(r.canPlay(o), isTrue, reason: o.id);
      }
      expect(r.canPlay(first), isFalse);
      expect(r.canPlay(added), isFalse);
    });

    test('an installed model that is not in the catalog is left out', () async {
      final r = await roster({'gone'});
      expect(r.installedModels, isEmpty);
      const gone = ModelInfo(id: 'gone', label: 'G', uri: 'u', approxMb: 1);
      expect(r.canPlay(gone), isFalse);
    });

    test('follows the downloads, the catalog and the answer mode', () async {
      final r = await roster({});
      var changes = 0;
      void changed() => changes++;
      r.addListener(changed);
      store.installedIds.add(first.id);
      await downloads.refresh();
      expect(changes, greaterThan(0));
      expect(r.canPlay(first), isTrue);

      changes = 0;
      await catalog.remove(added);
      expect(changes, 1);
      expect([for (final e in r.models) e.model], modelCatalog);

      expect(r.detail(added), '~100 MB');
      mode = AnswerMode.score;
      expect(r.detail(added), '~100 MB · No reasons');
      expect(r.detail(greedyBot), greedyBot.detail);

      changes = 0;
      r.removeListener(changed);
      await downloads.refresh();
      expect(changes, 0);
    });

    group('the players of a match', () {
      final careful = botById('careful')!;

      test('without a model: the Greedy bot twice', () async {
        final r = await roster({});
        expect(r.matchPlayers(null, null), (greedyBot, greedyBot));
      });

      test('with one model: it against the Greedy bot', () async {
        final r = await roster({second.id});
        expect(r.matchPlayers(null, null), (second, greedyBot));
      });

      test('with two or more models: the first two', () async {
        expect((await roster({first.id, added.id})).matchPlayers(null, null), (
          first,
          added,
        ));
        final all = await roster({first.id, second.id, added.id});
        expect(all.matchPlayers(null, null), (first, second));
      });

      test('a pick is kept, whatever the other seat has', () async {
        final r = await roster({first.id, second.id});
        expect(r.matchPlayers(second, null), (second, second));
        expect(r.matchPlayers(null, first), (first, first));
        expect(r.matchPlayers(careful, first), (careful, first));
        expect(r.matchPlayers(greedyBot, careful), (greedyBot, careful));
      });

      test('a pick that was uninstalled gives way to the default', () async {
        final r = await roster({first.id, second.id, added.id});
        expect(r.matchPlayers(added, added), (added, added));
        store.installedIds.remove(added.id);
        await downloads.refresh();
        expect(r.matchPlayers(added, added), (first, second));
        expect(r.matchPlayers(added, careful), (first, careful));
        store.installedIds.clear();
        await downloads.refresh();
        expect(r.matchPlayers(added, first), (greedyBot, greedyBot));
      });
    });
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

  // The one place that pins these texts: other tests take them from the
  // catalog. Saved games name the bots by their ids.
  test('the ids, labels and details of the built-in bots', () {
    expect(
      [for (final b in builtInBots) (b.id, b.label, b.detail)],
      [
        ('greedy', 'Greedy bot', 'Built in · instant'),
        ('careful', 'Careful bot', 'Built in · instant'),
        ('teacher', 'Teacher bot', 'Built in · up to 10 s a move'),
        ('neural', 'Neural bot', 'Built in · instant'),
        (
          'neural-search',
          'Thinking Neural bot',
          'Built in · thinks a few seconds',
        ),
      ],
    );
    expect(botById('teacher'), same(builtInBots[2]));
    expect(botById('gone'), isNull);
  });

  test('only the Thinking Neural bot is called the strongest', () {
    expect([
      for (final b in builtInBots)
        if (b.description.toLowerCase().contains('strongest')) b.id,
    ], ['neural-search']);
  });
}
