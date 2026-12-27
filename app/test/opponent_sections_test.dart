import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/models/model_downloads.dart';
import 'package:gin_app/src/models/opponent.dart';
import 'package:gin_app/src/models/opponent_roster.dart';
import 'package:gin_app/src/ui/bots_screen.dart';
import 'package:gin_app/src/ui/opponent_sections.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_device_services.dart';
import 'support/fake_model_store.dart';
import 'support/memory_added_models_file.dart';
import 'support/phone_view.dart';

final _terse = testModels.firstWhere((m) => m.id == 'terse-0.8b');
final _botNames = [for (final b in builtInBots) b.label].join(', ');

/// A roster of the built-in bots and [models], of which [installed] are on
/// the phone.
Future<OpponentRoster> _roster(
  WidgetTester tester, {
  required List<ModelInfo> models,
  Set<String> installed = const {},
}) async {
  final device = FakeDeviceServices();
  addTearDown(device.dispose);
  final catalog = ModelCatalog(file: MemoryAddedModelsFile(), builtIn: models);
  final downloads = ModelDownloads(
    store: FakeModelStore(installed: installed),
    catalog: catalog,
    device: device,
  );
  addTearDown(downloads.dispose);
  await tester.runAsync(downloads.refresh);
  return OpponentRoster(
    downloads: downloads,
    catalog: catalog,
    mode: () => AnswerMode.jsonReason,
  );
}

/// Shows the sections with tiles that say `<name> <installed>`.
Future<void> _show(
  WidgetTester tester, {
  List<ModelInfo> models = testModels,
  Set<String> installed = const {},
  bool onlyInstalled = false,
  String? seat,
  Color? accent,
  Opponent? selected,
}) async {
  setPhoneView(tester);
  final roster = await _roster(tester, models: models, installed: installed);
  await pumpThemed(
    tester,
    Scaffold(
      body: SingleChildScrollView(
        child: OpponentSections(
          roster: roster,
          onlyInstalled: onlyInstalled,
          gap: 8,
          seat: seat,
          accent: accent,
          selected: selected,
          tile: (o, {installed}) => Text('${o.label} $installed'),
        ),
      ),
    ),
  );
}

Finder _header(String title) =>
    find.bySemanticsLabel(RegExp('^$title, \\d+(, |\$)'));

Future<void> _toggle(WidgetTester tester, String title) async {
  await tester.tap(_header(title));
  await tester.pump();
}

void _expectOpen(WidgetTester tester, String title, bool open) => expect(
  tester.getSemantics(_header(title)),
  isSemantics(
    isButton: true,
    hasTapAction: true,
    hasExpandedState: true,
    isExpanded: open,
  ),
);

void main() {
  testWidgets('Bots start open and Models closed, with the names of the '
      'closed one', (tester) async {
    await _show(tester);
    _expectOpen(tester, 'Bots', true);
    _expectOpen(tester, 'Models', false);
    for (final bot in builtInBots) {
      expect(find.text('${bot.label} null'), findsOneWidget);
    }
    expect(find.text('Terse 0.8B false'), findsNothing);
    expect(find.text('Chatty 2B, Terse 0.8B'), findsOneWidget);
    expect(find.text(_botNames), findsNothing);
  });

  testWidgets('tapping a header shows or hides its tiles', (tester) async {
    await _show(tester);
    await _toggle(tester, 'Models');
    _expectOpen(tester, 'Models', true);
    expect(find.text('Terse 0.8B false'), findsOneWidget);
    expect(find.text('Chatty 2B, Terse 0.8B'), findsNothing);

    await _toggle(tester, 'Bots');
    _expectOpen(tester, 'Bots', false);
    expect(find.text('${level1Bot.label} null'), findsNothing);
    expect(find.text(_botNames), findsOneWidget);
    expect(find.text('Terse 0.8B false'), findsOneWidget);

    await _toggle(tester, 'Models');
    _expectOpen(tester, 'Models', false);
    expect(find.text('Terse 0.8B false'), findsNothing);
    expect(find.text('Chatty 2B, Terse 0.8B'), findsOneWidget);
  });

  testWidgets('there is no Models section without a model', (tester) async {
    await _show(tester, models: const []);
    expect(_header('Bots'), findsOneWidget);
    expect(_header('Models'), findsNothing);
    expect(find.text('MODELS'), findsNothing);
  });

  testWidgets('a tile is told whether its model is installed', (tester) async {
    await _show(tester, installed: {_terse.id});
    await _toggle(tester, 'Models');
    expect(find.text('Chatty 2B false'), findsOneWidget);
    expect(find.text('Terse 0.8B true'), findsOneWidget);
  });

  testWidgets('with onlyInstalled the other models are left out', (
    tester,
  ) async {
    await _show(tester, installed: {_terse.id}, onlyInstalled: true);
    expect(find.bySemanticsLabel('Models, 1'), findsOneWidget);
    await _toggle(tester, 'Models');
    expect(find.text('Terse 0.8B true'), findsOneWidget);
    expect(find.textContaining('Chatty 2B'), findsNothing);
  });

  testWidgets('with onlyInstalled and none installed there is no Models '
      'section', (tester) async {
    await _show(tester, onlyInstalled: true);
    expect(_header('Bots'), findsOneWidget);
    expect(find.text('MODELS'), findsNothing);
  });

  testWidgets('a closed section with the pick shows it in the accent colour, '
      'and its header says the seat and the pick', (tester) async {
    await _show(tester, seat: 'Seat 2', accent: Colors.pink, selected: _terse);
    final shown = tester.widget<Text>(find.text('Selected: Terse 0.8B'));
    expect(shown.style!.color, Colors.pink);
    expect(
      find.bySemanticsLabel('Seat 2: Models, 2, Selected: Terse 0.8B'),
      findsOneWidget,
    );
    // The header says it already.
    expect(find.bySemanticsLabel('Selected: Terse 0.8B'), findsNothing);
    expect(find.text('Chatty 2B, Terse 0.8B'), findsNothing);

    await _toggle(tester, 'Seat 2: Models');
    expect(find.bySemanticsLabel('Seat 2: Models, 2'), findsOneWidget);
    expect(find.text('Selected: Terse 0.8B'), findsNothing);
  });

  testWidgets('a closed section without the pick shows its names', (
    tester,
  ) async {
    await _show(
      tester,
      seat: 'Seat 1',
      accent: Colors.pink,
      selected: level1Bot,
    );
    expect(find.bySemanticsLabel('Seat 1: Models, 2'), findsOneWidget);
    expect(find.text('Chatty 2B, Terse 0.8B'), findsOneWidget);

    await _toggle(tester, 'Seat 1: Bots');
    expect(
      find.bySemanticsLabel(
        'Seat 1: Bots, ${builtInBots.length}, Selected: Level 1 bot',
      ),
      findsOneWidget,
    );
  });

  group('the ? button', () {
    late final help = find.bySemanticsLabel('How the bots think');

    testWidgets('is only in the Bots header, open or closed, and at least '
        '44 x 44', (tester) async {
      await _show(tester);
      void check() {
        expectOnScreen(tester, help, tappable: true);
        final bots = tester.getRect(_header('Bots'));
        expect(tester.getRect(help).center.dy, bots.center.dy);
        expect(tester.getRect(help).overlaps(bots), isFalse);
        expect(
          tester.getSemantics(help),
          isSemantics(isButton: true, hasTapAction: true),
        );
      }

      check();
      await _toggle(tester, 'Bots');
      check();
    });

    for (final open in [true, false]) {
      testWidgets('opens the page and leaves the section '
          '${open ? 'open' : 'closed'}', (tester) async {
        await _show(tester);
        if (!open) await _toggle(tester, 'Bots');
        await tester.tap(help);
        await tester.pumpAndSettle();
        expect(find.byType(BotsScreen), findsOneWidget);

        await tester.tap(find.bySemanticsLabel('Back'));
        await tester.pumpAndSettle();
        expect(find.byType(BotsScreen), findsNothing);
        _expectOpen(tester, 'Bots', open);
      });
    }
  });
}
