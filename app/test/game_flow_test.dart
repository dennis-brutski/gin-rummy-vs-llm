import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/ui/game_flow.dart';
import 'package:gin_app/src/ui/hand_result_screen.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart';

import 'support/fake_pacing.dart';
import 'support/memory_added_models_file.dart';
import 'support/positions.dart';
import 'package:material_ui/material_ui.dart' hide Action, Card;

const _delay = Duration(seconds: 3);

/// Tells whether it was disposed.
class _Controller extends GameController {
  _Controller(Position at)
    : super(
        seats: [
          SeatInfo(name: 'Greedy bot', kind: 'bot', player: GreedyPlayer()),
          SeatInfo(name: 'Greedy bot', kind: 'bot', player: GreedyPlayer()),
        ],
        seed: at.seed,
        store: MemoryGameStore(),
        replay: at.actions,
        // The bots wait, so a hand ends only when a test plays it on.
        pacing: SteppedPacing(),
      );

  bool disposed = false;

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

/// A game whose next move ends the first hand or, when [gameOver], the game.
_Controller _lastMove({bool gameOver = false}) =>
    _Controller((gameOver ? greedyGame : greedyFirstHand).back(1));

/// A game restored at the end of its first hand.
_Controller _ended() => _Controller(greedyFirstHand);

/// Any screen will do: the flow notices the end of a hand by itself.
const _screen = Scaffold(body: Text('The screen'));

/// The hand result of [c]'s game, as the app shows it.
Widget Function(VoidCallback, VoidCallback) _result(GameController c) =>
    (onNext, onHome) => HandResultScreen(
      controller: c,
      catalog: builtInCatalog(),
      onNext: onNext,
      onHome: onHome,
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _show(
  WidgetTester tester,
  GameController c, {
  Duration? autoContinue,
}) async {
  _phone(tester);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: GameFlow(
        controller: c,
        handResult: _result(c),
        autoContinue: autoContinue,
        screen: _screen,
      ),
    ),
  );
  await _settle(tester);
}

/// Pushes the flow over a home page, as the app does.
Future<NavigatorState> _open(WidgetTester tester, GameController c) async {
  _phone(tester);
  await tester.pumpWidget(
    MaterialApp(theme: buildTheme(), home: const Text('Home page')),
  );
  final nav = tester.state<NavigatorState>(find.byType(Navigator));
  unawaited(
    nav.push(
      MaterialPageRoute<void>(
        builder: (_) => GameFlow(
          controller: c,
          handResult: _result(c),
          screen: _screen,
        ),
      ),
    ),
  );
  await _settle(tester);
  return nav;
}

/// Plays until the hand is over, stepping a paused game.
Future<void> _finishHand(WidgetTester tester, GameController c) async {
  for (var i = 0; i < 300 && c.lastHandResult == null; i++) {
    unawaited(c.paused ? c.step() : c.start());
    await tester.pump(const Duration(milliseconds: 1));
  }
  expect(c.lastHandResult, isNotNull);
  await _settle(tester);
}

/// Lets a route's transition finish, well within [_delay].
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

/// Every hand result there is, also one covered by another.
final _results = find.byType(HandResultScreen, skipOffstage: false);

void main() {
  testWidgets('the result is shown once per hand', (tester) async {
    final c = _lastMove()..pause();
    await _show(tester, c);
    expect(_results, findsNothing);
    expect(find.text('The screen'), findsOneWidget);

    await _finishHand(tester, c);
    expect(_results, findsOneWidget);
    c.setSpeed(2);
    await _settle(tester);
    expect(_results, findsOneWidget, reason: 'other news is not a new hand');

    await tester.tap(find.text('Next hand'));
    await _settle(tester);
    expect(_results, findsNothing);
    expect(c.state.handNo, 2);

    await _finishHand(tester, c);
    expect(_results, findsOneWidget);
    expect(c.state.handNo, 2);
  });

  testWidgets('a game restored at the end of a hand shows the result at once', (
    tester,
  ) async {
    final c = _ended();
    await _show(tester, c);
    expect(_results, findsOneWidget);
  });

  testWidgets('system back does not leave the result', (tester) async {
    await _show(tester, _ended());
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(_results, findsOneWidget);
  });

  testWidgets('Home leaves the game and disposes the controller', (
    tester,
  ) async {
    final c = _lastMove(gameOver: true);
    await _open(tester, c);
    await _finishHand(tester, c);
    expect(c.state.phase, Phase.gameOver);
    expect(c.disposed, isFalse);
    await tester.tap(find.text('Home'));
    await _settle(tester);
    await _settle(tester);
    expect(find.text('Home page'), findsOneWidget);
    expect(find.byType(GameFlow, skipOffstage: false), findsNothing);
    expect(c.disposed, isTrue);
  });

  testWidgets('a hand that ends while the game is being left shows nothing', (
    tester,
  ) async {
    final c = _lastMove()..pause();
    final nav = await _open(tester, c);
    nav.pop();
    await tester.pump();
    unawaited(c.step());
    await tester.pump(const Duration(milliseconds: 1));
    expect(c.lastHandResult, isNotNull);
    expect(c.disposed, isFalse, reason: 'the screen is still on its way out');
    await _settle(tester);
    await _settle(tester);
    expect(_results, findsNothing);
    expect(find.text('Home page'), findsOneWidget);
  });

  testWidgets('another controller replaces the first and its result', (
    tester,
  ) async {
    final c1 = _ended();
    await _show(tester, c1);
    final c2 = _ended();
    expect(c2.state.handNo, c1.state.handNo);
    await _show(tester, c2);
    await _settle(tester);
    expect(c1.disposed, isTrue);
    expect(c2.disposed, isFalse);
    expect(_results, findsOneWidget);
    expect(tester.widget<HandResultScreen>(_results).controller, same(c2));
    await tester.tap(find.text('Next hand'));
    await _settle(tester);
    expect(c2.state.handNo, 2);
    await tester.pumpWidget(const SizedBox());
    expect(c2.disposed, isTrue);
  });

  group('auto-continue', () {
    testWidgets('deals the next hand after its delay', (tester) async {
      final c = _ended();
      await _show(tester, c, autoContinue: _delay);
      await tester.pump(const Duration(seconds: 2));
      expect(_results, findsOneWidget);
      expect(c.state.handNo, 1);
      await tester.pump(const Duration(seconds: 1));
      await _settle(tester);
      expect(_results, findsNothing);
      expect(c.state.handNo, 2);
    });

    testWidgets('does not happen without a delay', (tester) async {
      final c = _ended();
      await _show(tester, c);
      await tester.pump(const Duration(minutes: 1));
      expect(_results, findsOneWidget);
      expect(c.state.handNo, 1);
    });

    testWidgets('does not skip a hand after Next hand', (tester) async {
      final c = _ended();
      await _show(tester, c, autoContinue: _delay);
      c.pause();
      await tester.tap(find.text('Next hand'));
      await _settle(tester);
      await _finishHand(tester, c);
      c.resume();
      await tester.pump(const Duration(seconds: 5));
      expect(_results, findsOneWidget, reason: 'paused when the hand ended');
      expect(c.state.handNo, 2);
    });

    testWidgets('does not happen when the hand ends paused', (tester) async {
      final c = _ended()..pause();
      await _show(tester, c, autoContinue: _delay);
      c.resume();
      await tester.pump(const Duration(seconds: 10));
      await _settle(tester);
      expect(_results, findsOneWidget);
      expect(c.state.handNo, 1);
    });

    testWidgets('does not happen when paused as the time is up', (
      tester,
    ) async {
      final c = _ended();
      await _show(tester, c, autoContinue: _delay);
      c.pause();
      await tester.pump(const Duration(seconds: 10));
      await _settle(tester);
      expect(_results, findsOneWidget);
      expect(c.state.handNo, 1);
      await tester.tap(find.text('Next hand'));
      await _settle(tester);
      expect(_results, findsNothing);
      expect(c.state.handNo, 2);
    });

    testWidgets('does not happen after the end of the game', (tester) async {
      final c = _lastMove(gameOver: true);
      await _show(tester, c, autoContinue: _delay);
      await _finishHand(tester, c);
      expect(c.state.phase, Phase.gameOver);
      await tester.pump(const Duration(seconds: 10));
      await _settle(tester);
      expect(_results, findsOneWidget);
      expect(find.text('Home'), findsOneWidget);
    });
  });
}
