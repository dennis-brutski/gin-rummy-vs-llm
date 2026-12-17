import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/hand_arrangement.dart';
import 'package:gin_app/src/game/human_player.dart';
import 'package:gin_app/src/ui/arranged_hand.dart';
import 'package:gin_app/src/ui/knock_sheet.dart';
import 'package:gin_app/src/ui/table_screen.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:material_ui/material_ui.dart' hide Action, Card;

import 'support/fake_pacing.dart';
import 'support/memory_added_models_file.dart';
import 'support/positions.dart';

const _title = 'Which melds do you lay down?';

List<Card> _cards(String text) => Card.parseAll(text);

/// Hand A of the plan: `2♥ 3♥ 4♥` or `4♣ 4♥ 4♠`, and `7♦ 8♦ 9♦ 10♦`.
final _handA = _cards('A♠ 2♥ 3♥ 4♣ 4♥ 4♠ 7♦ 8♦ 9♦ 10♦');

/// You, to move at [p], against the Greedy bot; disposed after the test.
GameController _controller(Position p) {
  final c = GameController(
    seats: [
      SeatInfo(name: 'You', kind: 'human', player: HumanPlayer()),
      SeatInfo(name: 'Greedy bot', kind: 'bot', player: GreedyPlayer()),
    ],
    seed: p.seed,
    store: MemoryGameStore(),
    replay: p.actions,
    pacing: const InstantPacing(),
  );
  addTearDown(c.dispose);
  return c;
}

Future<void> _show(
  WidgetTester tester,
  GameController c, {
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: TableScreen(controller: c, catalog: builtInCatalog()),
    ),
  );
  await tester.pump();
}

/// Taps the visible left edge of a card in the hand.
Future<void> _tapCard(WidgetTester tester, Card card) async {
  final f = find.bySemanticsLabel(card.toString());
  expect(f, findsOneWidget, reason: '$card is not shown');
  await tester.tapAt(tester.getTopLeft(f) + const Offset(4, 40));
  await tester.pump();
}

/// Selects the discard of [knock] and presses `Knock`, then lets the sheet
/// open.
Future<void> _pressKnock(WidgetTester tester, Knock knock) async {
  await _tapCard(tester, knock.discard);
  await tester.tap(find.text('Knock'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

HandArrangement _shown(WidgetTester tester) =>
    tester.widget<ArrangedHand>(find.byType(ArrangedHand)).arrangement;

bool _over(GameState s) =>
    s.phase == Phase.handOver || s.phase == Phase.gameOver;

void main() {
  group('cardsToAdd', () {
    final seen = _handA.toSet();
    final fours = _cards('4♣ 4♥ 4♠');
    final hearts = _cards('2♥ 3♥ 4♥');
    final diamonds = _cards('7♦ 8♦ 9♦ 10♦');

    test('the 4s and the diamonds', () {
      expect(cardsToAdd([fours, diamonds], seen), _cards('4♦ 6♦ J♦'));
    });

    test('the hearts and the diamonds, by rank then suit', () {
      expect(cardsToAdd([hearts, diamonds], seen), _cards('A♥ 5♥ 6♦ J♦'));
    });

    test('leaves out cards seen', () {
      expect(
        cardsToAdd([fours, diamonds], {...seen, Card.parse('J♦')}),
        _cards('4♦ 6♦'),
      );
    });
  });

  testWidgets('a knock with a choice opens the sheet; the second way scores '
      'and replays the same', (tester) async {
    final c = _controller(knockChoicePosition);
    final knock = choiceKnock(c.state);
    await _show(tester, c);
    final ways = knockWays(c.state, knock.discard);
    final seen = {...c.state.hands[0], ...c.state.discardPile};

    await _pressKnock(tester, knock);
    expect(find.text(_title), findsOneWidget);
    expect(_over(c.state), isFalse);
    expect(find.bySemanticsLabel(RegExp('^Lowest deadwood')), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel(RegExp('^Lowest deadwood'))),
      isSemantics(isSelected: true),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel(RegExp('^Another way')).first),
      isSemantics(isSelected: false),
    );
    expect(find.text('Knock with ${ways[0].deadwoodPoints}'), findsOneWidget);
    expect(find.text('Deadwood ${ways[1].deadwoodPoints}'), findsWidgets);
    final adds = cardsToAdd(ways[1].melds, seen);
    expect(
      find.text(
        'Your opponent could add: '
        '${adds.isEmpty ? 'nothing' : adds.join(', ')}',
      ),
      findsWidgets,
    );

    await tester.tap(find.bySemanticsLabel(RegExp('^Another way')).first);
    await tester.pump();
    final confirm = 'Knock with ${ways[1].deadwoodPoints}';
    expect(find.text(confirm), findsOneWidget);
    await tester.tap(find.text(confirm));
    await tester.pumpAndSettle();
    expect(find.text(_title), findsNothing);

    expect(_over(c.state), isTrue);
    final hand = c.state.lastHand!;
    expect(hand.knockerMelds!.melds, unorderedEquals(ways[1].melds));
    final ids = [for (final h in c.state.history) h.action.id];
    expect(ids.last, Knock(knock.discard, melds: ways[1].melds).id);

    final replayed = replaySteps(knockChoicePosition.seed, ids)!.last.state;
    final again = replayed.lastHand!;
    expect(again.knockerMelds!.melds, unorderedEquals(ways[1].melds));
    expect(
      (again.winner, again.points, again.undercut),
      (hand.winner, hand.points, hand.undercut),
    );
    expect(replayed.scores, c.state.scores);
  });

  testWidgets('confirming the first way sends its melds', (tester) async {
    final c = _controller(knockChoicePosition);
    final knock = choiceKnock(c.state);
    await _show(tester, c);
    final ways = knockWays(c.state, knock.discard);
    await _pressKnock(tester, knock);
    await tester.tap(find.text('Knock with ${ways[0].deadwoodPoints}'));
    await tester.pumpAndSettle();
    expect(
      c.state.history.last.action.id,
      Knock(knock.discard, melds: ways[0].melds).id,
    );
  });

  testWidgets('with one way, Knock ends the hand without a sheet', (
    tester,
  ) async {
    final c = _controller(knockPosition);
    final knock = legalActions(c.state).whereType<Knock>().first;
    await _show(tester, c);
    await _pressKnock(tester, knock);
    expect(find.text(_title), findsNothing);
    expect(_over(c.state), isTrue);
    expect(c.state.history.last.action.id, knock.id);
  });

  testWidgets('gin ends the hand without a sheet', (tester) async {
    final c = _controller(ginPosition);
    final gin = legalActions(c.state).whereType<Gin>().first;
    await _show(tester, c);
    await _tapCard(tester, gin.discard);
    await tester.tap(find.text('Gin'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(_title), findsNothing);
    expect(_over(c.state), isTrue);
  });

  testWidgets('Back closes the sheet and changes nothing', (tester) async {
    final c = _controller(knockChoicePosition);
    final knock = choiceKnock(c.state);
    await _show(tester, c);
    await _pressKnock(tester, knock);
    final state = c.state;
    final shown = _shown(tester);

    await tester.tap(find.bySemanticsLabel(RegExp('^Another way')).first);
    await tester.pump();
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text(_title), findsNothing);
    expect(identical(c.state, state), isTrue);
    expect(_shown(tester), shown);
    expect(c.humanLegal, isNotEmpty);
    expect(find.text('Knock'), findsOneWidget);
  });

  testWidgets('the system back button closes the sheet and changes nothing', (
    tester,
  ) async {
    final c = _controller(knockChoicePosition);
    final knock = choiceKnock(c.state);
    await _show(tester, c);
    await _pressKnock(tester, knock);
    final state = c.state;
    final shown = _shown(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(_title), findsNothing);
    expect(find.byType(TableScreen), findsOneWidget);
    expect(identical(c.state, state), isTrue);
    expect(_shown(tester), shown);
    expect(c.humanLegal, isNotEmpty);
  });

  testWidgets('two fast taps on the confirm button knock once', (tester) async {
    final c = _controller(knockChoicePosition);
    final knock = choiceKnock(c.state);
    await _show(tester, c);
    final ways = knockWays(c.state, knock.discard);
    final before = c.state.history.length;
    await _pressKnock(tester, knock);
    final confirm = find.text('Knock with ${ways[0].deadwoodPoints}');
    await tester.tap(confirm);
    await tester.tap(confirm, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(c.state.history, hasLength(before + 1));
    expect(c.state.history.last.action, isA<Knock>());
    expect(find.byType(TableScreen), findsOneWidget);
  });

  testWidgets('the sheet fits 360x640 at text scale 1.3', (tester) async {
    await tester.runAsync(() async {
      final inter = FontLoader('Inter')
        ..addFont(rootBundle.load('assets/fonts/Inter.ttf'));
      final grotesk = FontLoader('Space Grotesk')
        ..addFont(rootBundle.load('assets/fonts/SpaceGrotesk.ttf'));
      await inter.load();
      await grotesk.load();
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump();
    final c = _controller(knockChoicePosition);
    final knock = choiceKnock(c.state);
    await _show(tester, c, size: const Size(360, 640), textScale: 1.3);
    final ways = knockWays(c.state, knock.discard);
    await _pressKnock(tester, knock);
    expect(tester.takeException(), isNull);
    expect(find.text(_title), findsOneWidget);
    for (final text in ['Back', 'Knock with ${ways[0].deadwoodPoints}']) {
      final r = tester.getRect(find.text(text));
      expect(r.top, greaterThanOrEqualTo(0));
      expect(r.bottom, lessThanOrEqualTo(640));
      expect(r.left, greaterThanOrEqualTo(0));
      expect(r.right, lessThanOrEqualTo(360));
    }
  });

  testWidgets('showKnockSheet marks the way on your table', (tester) async {
    final ways = meldChoices(_handA);
    MeldResult? chosen;
    var closed = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              chosen = await showKnockSheet(
                context,
                choices: ways,
                onTable: [ways[1].melds[1], ways[1].melds[0]],
                seen: _handA.toSet(),
              );
              closed = true;
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Lowest deadwood'), findsOneWidget);
    expect(find.text('Another way · your table now'), findsOneWidget);
    expect(find.text('Deadwood 6'), findsOneWidget);
    expect(find.text('Deadwood 9'), findsOneWidget);
    expect(find.text('Your opponent could add: 4♦, 6♦, J♦'), findsOneWidget);
    expect(
      find.text('Your opponent could add: A♥, 5♥, 6♦, J♦'),
      findsOneWidget,
    );
    expect(find.text('Knock with 6'), findsOneWidget);
    await tester.tap(find.text('Another way · your table now'));
    await tester.pump();
    await tester.tap(find.text('Knock with 9'));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(chosen, same(ways[1]));
  });
}
