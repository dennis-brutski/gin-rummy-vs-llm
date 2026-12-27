import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/models/model_downloads.dart';
import 'package:gin_app/src/models/opponent_roster.dart';
import 'package:gin_app/src/ui/opponent_sections.dart';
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
    final first = testModels[0];
    final second = testModels[1];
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
        for (final m in testModels.skip(1))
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
      expect([for (final e in r.models) e.model], testModels);

      expect(r.detail(added), '~100 MB');
      mode = AnswerMode.score;
      expect(r.detail(added), '~100 MB · No reasons');
      expect(r.detail(level1Bot), level1Bot.detail);

      changes = 0;
      r.removeListener(changed);
      await downloads.refresh();
      expect(changes, 0);
    });

    group('the players of a match', () {
      final thinking = botById('level2')!;

      test('without a model: the Level 1 bot twice', () async {
        final r = await roster({});
        expect(r.matchPlayers(null, null), (level1Bot, level1Bot));
      });

      test('with one model: it against the Level 1 bot', () async {
        final r = await roster({second.id});
        expect(r.matchPlayers(null, null), (second, level1Bot));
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
        expect(r.matchPlayers(thinking, first), (thinking, first));
        expect(r.matchPlayers(level1Bot, thinking), (level1Bot, thinking));
      });

      test('a pick that was uninstalled gives way to the default', () async {
        final r = await roster({first.id, second.id, added.id});
        expect(r.matchPlayers(added, added), (added, added));
        store.installedIds.remove(added.id);
        await downloads.refresh();
        expect(r.matchPlayers(added, added), (first, second));
        expect(r.matchPlayers(added, thinking), (first, thinking));
        store.installedIds.clear();
        await downloads.refresh();
        expect(r.matchPlayers(added, first), (level1Bot, level1Bot));
      });
    });
  });

  test('a screen reader says name and description, for a model its badge '
      'between them', () {
    for (final b in builtInBots) {
      expect(opponentLabel(b), '${b.label}, ${b.description}');
    }
    final m = testModels.first;
    expect(
      opponentLabel(m, badge: 'Installed'),
      '${m.label}, Installed, ${m.description}',
    );
  });

  test('every bot and catalog model has a description', () {
    for (final o in [...builtInBots, ...modelCatalog]) {
      expect(o.description, isNotEmpty, reason: o.id);
      expect(o.description, isNot('Added by you'), reason: o.id);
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
  test('the ids, texts and networks of the built-in bots', () {
    expect(
      [
        for (final b in builtInBots)
          (b.id, b.label, b.description, b.detail, b.network),
      ],
      [
        (
          'level1',
          'Level 1 bot',
          'Plays by instinct: its network looks at the cards once and picks a '
              'move.',
          'net512-r1 · no search · instant',
          'net512-r1',
        ),
        (
          'level2',
          'Level 2 bot',
          'Tries its 4 best moves against hands you might hold.',
          'net512-r1 · Monte Carlo, 60–960 deals · a few seconds',
          'net512-r1',
        ),
        (
          'level3',
          'Level 3 bot',
          'Tries its 8 best moves, with a larger network and more hands.',
          'net1024-r4 · Monte Carlo, 120–1,920 deals · slowest',
          'net1024-r4',
        ),
      ],
    );
    expect(botById('level1'), same(level1Bot));
    expect(botById('level2'), same(level2Bot));
    expect(botById('level3'), same(level3Bot));
    for (final gone in ['greedy', 'careful', 'teacher', 'gone']) {
      expect(botById(gone), isNull, reason: gone);
    }
  });

  test('no bot is called the strongest', () {
    for (final b in builtInBots) {
      expect(
        '${b.label} ${b.description} ${b.detail}'.toLowerCase(),
        isNot(contains('strongest')),
      );
    }
  });
}
