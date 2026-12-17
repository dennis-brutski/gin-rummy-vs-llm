import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/ui/game_flow.dart';
import 'package:gin_app/src/ui/hand_result_screen.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart';

import 'support/memory_added_models_file.dart';
import 'package:material_ui/material_ui.dart' hide Action, Card;

const _seed = 1;
const _delay = Duration(seconds: 3);

/// The actions of Greedy against itself on [_seed], up to the end of the first
/// hand or, when [gameOver], of the game.
Future<List<String>> _ids({bool gameOver = false}) async {
  final bot = GreedyPlayer();
  final ids = <String>[];
  var s = newGame(_seed);
  while (s.phase != Phase.gameOver) {
    if (s.phase == Phase.handOver) {
      if (!gameOver) return ids;
      s = nextHand(s);
      continue;
    }
    final d = await bot.decide(viewFor(s, s.turn), legalActions(s));
    ids.add(d.action.id);
    s = apply(s, d.action);
  }
  return ids;
}

/// Tells whether it was disposed.
class _Controller extends GameController {
  _Controller(List<String> replay)
    : super(
        seats: [
          SeatInfo(name: 'Greedy bot', kind: 'bot', player: GreedyPlayer()),
          SeatInfo(name: 'Greedy bot', kind: 'bot', player: GreedyPlayer()),
        ],
        seed: _seed,
        store: MemoryGameStore(),
        replay: replay,
      );

  bool disposed = false;

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

/// A game whose next move ends the first hand or, when [gameOver], the game.
Future<_Controller> _lastMove({bool gameOver = false}) async {
  final ids = await _ids(gameOver: gameOver);
  return _Controller(ids.sublist(0, ids.length - 1));
}

/// A game restored at the end of its first hand.
Future<_Controller> _ended() async => _Controller(await _ids());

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

/// Unmounts the flow, which disposes its controller, so no timer is left.
Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 4));
}

/// Every hand result there is, also one covered by another.
final _results = find.byType(HandResultScreen, skipOffstage: false);

void main() {
  testWidgets('the result is shown once per hand', (tester) async {
    final c = (await _lastMove())..pause();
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
    await _close(tester);
  });

  testWidgets('a game restored at the end of a hand shows the result at once', (
    tester,
  ) async {
    final c = await _ended();
    await _show(tester, c);
    expect(_results, findsOneWidget);
    await _close(tester);
  });

  testWidgets('system back does not leave the result', (tester) async {
    await _show(tester, await _ended());
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(_results, findsOneWidget);
    await _close(tester);
  });

  testWidgets('Home leaves the game and disposes the controller', (
    tester,
  ) async {
    final c = await _lastMove(gameOver: true);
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
    await _close(tester);
  });

  testWidgets('a hand that ends while the game is being left shows nothing', (
    tester,
  ) async {
    final c = (await _lastMove())..pause();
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
    await _close(tester);
  });

  testWidgets('another controller replaces the first and its result', (
    tester,
  ) async {
    final c1 = await _ended();
    await _show(tester, c1);
    final c2 = await _ended();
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
    await _close(tester);
    expect(c2.disposed, isTrue);
  });

  group('auto-continue', () {
    testWidgets('deals the next hand after its delay', (tester) async {
      final c = await _ended();
      await _show(tester, c, autoContinue: _delay);
      await tester.pump(const Duration(seconds: 2));
      expect(_results, findsOneWidget);
      expect(c.state.handNo, 1);
      await tester.pump(const Duration(seconds: 1));
      await _settle(tester);
      expect(_results, findsNothing);
      expect(c.state.handNo, 2);
      await _close(tester);
    });

    testWidgets('does not happen without a delay', (tester) async {
      final c = await _ended();
      await _show(tester, c);
      await tester.pump(const Duration(minutes: 1));
      expect(_results, findsOneWidget);
      expect(c.state.handNo, 1);
      await _close(tester);
    });

    testWidgets('does not skip a hand after Next hand', (tester) async {
      final c = await _ended();
      await _show(tester, c, autoContinue: _delay);
      c.pause();
      await tester.tap(find.text('Next hand'));
      await _settle(tester);
      await _finishHand(tester, c);
      c.resume();
      await tester.pump(const Duration(seconds: 5));
      expect(_results, findsOneWidget, reason: 'paused when the hand ended');
      expect(c.state.handNo, 2);
      await _close(tester);
    });

    testWidgets('does not happen when the hand ends paused', (tester) async {
      final c = (await _ended())..pause();
      await _show(tester, c, autoContinue: _delay);
      c.resume();
      await tester.pump(const Duration(seconds: 10));
      await _settle(tester);
      expect(_results, findsOneWidget);
      expect(c.state.handNo, 1);
      await _close(tester);
    });

    testWidgets('does not happen when paused as the time is up', (
      tester,
    ) async {
      final c = await _ended();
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
      await _close(tester);
    });

    testWidgets('does not happen after the end of the game', (tester) async {
      final c = await _lastMove(gameOver: true);
      await _show(tester, c, autoContinue: _delay);
      await _finishHand(tester, c);
      expect(c.state.phase, Phase.gameOver);
      await tester.pump(const Duration(seconds: 10));
      await _settle(tester);
      expect(_results, findsOneWidget);
      expect(find.text('Home'), findsOneWidget);
      await _close(tester);
    });
  });
}
