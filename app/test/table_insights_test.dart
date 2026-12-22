import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/human_player.dart';
import 'package:gin_app/src/game/table_insights.dart';
import 'package:gin_app/src/settings.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart' show AnswerMode;

import 'support/fake_pacing.dart';
import 'support/fake_teacher.dart';
import 'support/positions.dart';
import 'support/scripted_players.dart';

/// You against a scripted bot at [position], or at a first deal; started,
/// and disposed after the test.
Future<GameController> _controller([
  Position? position,
  Player? opponent,
]) async {
  final c = GameController(
    seats: [
      SeatInfo(name: 'You', kind: 'human', player: HumanPlayer()),
      SeatInfo(
        name: 'Greedy bot',
        kind: 'bot',
        player: opponent ?? ScriptedPlayer(),
      ),
    ],
    seed: position?.seed ?? 1,
    store: MemoryGameStore(),
    replay: position?.actions ?? const [],
    pacing: const InstantPacing(),
  );
  addTearDown(c.dispose);
  await c.start();
  return c;
}

/// Makes [a] your move and lets the game go on to your next one.
Future<void> _act(GameController c, Action a) async {
  c.act(a);
  await pumpEventQueue();
}

/// A guessing network of one layer that ignores its inputs and thinks each
/// card a little likelier than the one before it.
final _net = NetWeights([
  (
    w: Float64List(guessInputs * guessOutputs),
    b: Float64List.fromList([
      for (var i = 0; i < guessOutputs; i++) i / guessOutputs,
    ]),
  ),
]);

/// Loads [_net], or what [answer] gives; counts the calls.
class _FakeWeights {
  _FakeWeights([this.answer]);

  Future<NetWeights> Function()? answer;
  int calls = 0;

  Future<NetWeights> call() {
    calls++;
    return answer?.call() ?? Future.value(_net);
  }
}

/// The insights under test; disposed after the test.
TableInsights _insights(
  GameController c,
  Settings settings, {
  _FakeWeights? weights,
  FakeTeacher? teacher,
}) {
  final i = TableInsights(
    controller: c,
    settings: settings,
    guessWeights: (weights ?? _FakeWeights()).call,
    teacher: (teacher ?? FakeTeacher()).call,
  );
  addTearDown(i.dispose);
  return i;
}

/// What is logged with [debugPrint] from now until the test ends.
List<String?> _logged() {
  final lines = <String?>[];
  final original = debugPrint;
  debugPrint = (line, {wrapWidth}) => lines.add(line);
  addTearDown(() => debugPrint = original);
  return lines;
}

/// What the opponent guesses of each card of your hand in [s].
Map<Card, double> _guess(GameState s) {
  final hand = s.hands[0];
  final chances = guessChances(viewFor(s, 1), _net, handSize: hand.length);
  return {
    for (final card in hand)
      card: chances[card.suit.index * 13 + card.rank - 1],
  };
}

void main() {
  group("the opponent's guess", () {
    test(
      'is worked out for each card of your hand, after every move',
      () async {
        final c = await _controller();
        final i = _insights(c, Settings(showGuess: true));
        await pumpEventQueue();
        expect(i.guesses, hasLength(10));
        expect(i.guesses, _guess(c.state));

        await _act(c, const PassUpcard());
        await _act(c, const DrawStock());
        expect(i.guesses, hasLength(11));
        expect(i.guesses, _guess(c.state));
      },
    );

    test('is worked out once per state', () async {
      final c = await _controller();
      final i = _insights(c, Settings(showGuess: true));
      await pumpEventQueue();
      final first = i.guesses;
      expect(first, isNotNull);
      expect(i.guesses, same(first));
      await _act(c, const PassUpcard());
      expect(i.guesses, isNot(same(first)));
    });

    test('is 1 for a card the opponent saw you take', () async {
      final c = await _controller();
      final i = _insights(c, Settings(showGuess: true));
      final upcard = c.state.discardPile.last;
      await _act(c, TakeUpcard(upcard));
      expect(i.guesses![upcard], 1);
    });

    test('comes once the weights are loaded, and tells', () async {
      final loading = Completer<NetWeights>();
      final c = await _controller();
      final weights = _FakeWeights(() => loading.future);
      final settings = Settings(showGuess: true);
      final i = _insights(c, settings, weights: weights);
      var told = 0;
      i.addListener(() => told++);
      await pumpEventQueue();
      expect(i.guesses, isNull);
      expect(told, 0);

      loading.complete(_net);
      await pumpEventQueue();
      expect(told, 1);
      expect(i.guesses, _guess(c.state));
    });

    test('another setting changed while the weights load asks for them no '
        'second time', () async {
      final loading = Completer<NetWeights>();
      final weights = _FakeWeights(() => loading.future);
      final settings = Settings(showGuess: true);
      _insights(await _controller(), settings, weights: weights);
      settings.mode = AnswerMode.score;
      await pumpEventQueue();
      expect(weights.calls, 1);
    });

    test('weights that fail to load give none; switching it on again tries '
        'again', () async {
      final c = await _controller();
      final weights = _FakeWeights(() async => throw StateError('no asset'));
      final settings = Settings(showGuess: true);
      final i = _insights(c, settings, weights: weights);
      await pumpEventQueue();
      expect(i.guesses, isNull);

      weights.answer = null;
      settings
        ..showGuess = false
        ..showGuess = true;
      await pumpEventQueue();
      expect(i.guesses, _guess(c.state));
    });

    test('while off, there is none and no weights load; switching it on or '
        'off applies at once', () async {
      final c = await _controller();
      final weights = _FakeWeights();
      final settings = Settings();
      final i = _insights(c, settings, weights: weights);
      await _act(c, const PassUpcard());
      expect(i.guesses, isNull);
      expect(weights.calls, 0);

      settings.showGuess = true;
      await pumpEventQueue();
      expect(i.guesses, _guess(c.state));
      settings.showGuess = false;
      expect(i.guesses, isNull);
      settings.showGuess = true;
      expect(i.guesses, _guess(c.state));
      expect(weights.calls, 1);
    });

    test('is gone once the hand is over', () async {
      final c = await _controller(ginPosition);
      final i = _insights(c, Settings(showGuess: true));
      await pumpEventQueue();
      expect(i.guesses, isNotNull);
      await _act(c, c.humanLegal.whereType<Gin>().first);
      expect(c.state.phase, anyOf(Phase.handOver, Phase.gameOver));
      expect(i.guesses, isNull);
    });
  });

  group("the Teacher's values", () {
    test(
      'are asked from your view with your legal actions, and told',
      () async {
        final fake = FakeTeacher();
        final c = await _controller();
        final i = _insights(c, Settings(showTeacher: true), teacher: fake);
        var told = 0;
        i.addListener(() => told++);
        final legal = c.humanLegal;
        expect(legal, hasLength(2));
        expect(fake.made, [160]);
        expect(fake.asked.single.legal, legal);
        expect(fake.asked.single.view.seat, 0);
        expect(fake.asked.single.view.hand, c.state.hands[0]);

        await pumpEventQueue();
        expect(told, 1);
        expect(i.teacher!.legal, legal);
        expect(i.teacher!.decision!.action, FakeTeacher.bestOf(legal));
      },
    );

    test('are asked once per state, by one Teacher', () async {
      final fake = FakeTeacher();
      final c = await _controller();
      final settings = Settings(showTeacher: true);
      final i = _insights(c, settings, teacher: fake);
      await pumpEventQueue();
      c.setSpeed(2); // Tells the listeners; the state stays.
      settings.mode = AnswerMode.score;
      await pumpEventQueue();
      expect(fake.asked, hasLength(1));
      expect(i.teacher!.ready, isTrue);

      // After two passes there is only the stock to draw from: no choice.
      await _act(c, const PassUpcard());
      expect(c.humanLegal, [const DrawStock()]);
      expect(i.teacher, isNull);
      expect(fake.asked, hasLength(1));

      await _act(c, const DrawStock());
      expect(fake.asked, hasLength(2));
      expect(fake.asked.last.legal, c.humanLegal);
      expect(fake.made, [160]);
    });

    test('a late answer is dropped, and the next question does not wait for '
        'it', () async {
      final fake = FakeTeacher(hold: true);
      final c = await _controller();
      final i = _insights(c, Settings(showTeacher: true), teacher: fake);
      expect(i.teacher!.ready, isFalse);
      await _act(c, TakeUpcard(c.state.discardPile.last));
      expect(c.state.phase, Phase.discard);
      expect(fake.asked, hasLength(2));

      fake.held.first.complete(FakeTeacher.answer(fake.asked.first.legal));
      await pumpEventQueue();
      expect(i.teacher!.legal, c.humanLegal);
      expect(i.teacher!.ready, isFalse);

      fake.held.last.complete(FakeTeacher.answer(c.humanLegal));
      await pumpEventQueue();
      expect(i.teacher!.legal, c.humanLegal);
      expect(i.teacher!.ready, isTrue);
    });

    test('are of the chosen deals; a new choice asks again for the same move '
        'and drops the old answer', () async {
      final fake = FakeTeacher(hold: true);
      final settings = Settings(showTeacher: true, teacherDeals: 640);
      final i = _insights(await _controller(), settings, teacher: fake);
      expect(fake.made, [640]);
      expect(fake.asked.single.deals, 640);

      settings.teacherDeals = 160;
      expect(fake.made, [640, 160]);
      expect(fake.asked, hasLength(2));
      expect(fake.asked.last.deals, 160);
      expect(fake.asked.last.legal, same(fake.asked.first.legal));
      expect(i.teacher!.ready, isFalse);

      // The 640-deal answer comes too late.
      final legal = fake.asked.first.legal;
      fake.held.first.complete(FakeTeacher.answer(legal));
      await pumpEventQueue();
      expect(i.teacher!.ready, isFalse);
      fake.held.last.complete(FakeTeacher.answer(legal));
      await pumpEventQueue();
      expect(i.teacher!.ready, isTrue);
    });

    test('while off, there are none and no Teacher is made', () async {
      final fake = FakeTeacher();
      final c = await _controller(knockPosition);
      final i = _insights(c, Settings(), teacher: fake);
      await _act(c, c.humanLegal.whereType<Discard>().first);
      expect(c.humanLegal, hasLength(greaterThan(1)));
      expect(i.teacher, isNull);
      expect(fake.made, isEmpty);
      expect(fake.asked, isEmpty);
    });

    test(
      'switched off, they are forgotten; switched on, asked again',
      () async {
        final fake = FakeTeacher(hold: true);
        final settings = Settings(showTeacher: true);
        final i = _insights(await _controller(), settings, teacher: fake);
        settings.showTeacher = false;
        expect(i.teacher, isNull);
        settings.showTeacher = true;
        expect(fake.asked, hasLength(2));

        // The answer to the forgotten question.
        final legal = fake.asked.first.legal;
        fake.held.first.complete(FakeTeacher.answer(legal));
        await pumpEventQueue();
        expect(i.teacher!.ready, isFalse);
      },
    );

    test('are gone once the hand is over, and nothing more is asked', () async {
      final fake = FakeTeacher();
      final c = await _controller(ginPosition);
      final i = _insights(c, Settings(showTeacher: true), teacher: fake);
      await pumpEventQueue();
      expect(i.teacher, isNotNull);
      await _act(c, c.humanLegal.whereType<Gin>().first);
      expect(c.state.phase, anyOf(Phase.handOver, Phase.gameOver));
      expect(i.teacher, isNull);
      expect(fake.asked, hasLength(1));
    });

    group('a question still running', () {
      late FakeTeacher fake;
      late GameController c;
      late Settings settings;
      late TableInsights i;

      Future<void> ask({Player? opponent}) async {
        fake = FakeTeacher(hold: true);
        c = await _controller(null, opponent);
        settings = Settings(showTeacher: true);
        i = TableInsights(
          controller: c,
          settings: settings,
          guessWeights: _FakeWeights().call,
          teacher: fake.call,
        );
        expect(fake.asked, hasLength(1));
        expect(fake.stopped, isEmpty);
      }

      test('is stopped when you move and have a new choice', () async {
        await ask();
        addTearDown(i.dispose);
        await _act(c, TakeUpcard(c.state.discardPile.last));
        expect(fake.asked, hasLength(2));
        expect(fake.stopped, [0]);
      });

      test("is stopped when it is the opponent's turn", () async {
        final gate = Completer<void>();
        await ask(opponent: GatedPlayer(ScriptedPlayer(), gate: gate));
        addTearDown(i.dispose);
        await _act(c, const PassUpcard());
        expect(c.state.turn, 1);
        expect(fake.stopped, [0]);
        expect(fake.asked, hasLength(1));
      });

      test('is stopped when the values are switched off', () async {
        await ask();
        addTearDown(i.dispose);
        settings.showTeacher = false;
        expect(fake.stopped, [0]);
      });

      test('is stopped when the number of deals changes', () async {
        await ask();
        addTearDown(i.dispose);
        settings.teacherDeals = 640;
        expect(fake.stopped, [0]);
        expect(fake.asked, hasLength(2));
      });

      test('is stopped when the insights are disposed', () async {
        await ask();
        i.dispose();
        expect(fake.stopped, [0]);
      });

      test(
        'goes on when neither the position nor its settings change',
        () async {
          await ask();
          addTearDown(i.dispose);
          c.setSpeed(2);
          settings
            ..mode = AnswerMode.score
            ..showGuess = true;
          await pumpEventQueue();
          expect(fake.stopped, isEmpty);
          expect(fake.asked, hasLength(1));
        },
      );

      test('logs a failure, but not once it is stopped', () async {
        final logged = _logged();
        await ask();
        addTearDown(i.dispose);
        await _act(c, TakeUpcard(c.state.discardPile.last));
        fake.held.first.completeError(StateError('too late'));
        await pumpEventQueue();
        expect(logged, isEmpty);

        fake.held.last.completeError(StateError('broken'));
        await pumpEventQueue();
        expect(logged, ['Teacher failed: Bad state: broken']);
      });
    });
  });

  test(
    'once disposed, it follows nothing and drops what is still to come',
    () async {
      final loading = Completer<NetWeights>();
      final fake = FakeTeacher(hold: true);
      final c = await _controller();
      final settings = Settings(showGuess: true, showTeacher: true);
      TableInsights(
        controller: c,
        settings: settings,
        guessWeights: () => loading.future,
        teacher: fake.call,
      ).dispose();

      // A told listener after dispose would throw.
      loading.complete(_net);
      fake.held.single.complete(FakeTeacher.answer(c.humanLegal));
      settings.teacherDeals = 640;
      await _act(c, const PassUpcard());
      expect(fake.asked, hasLength(1));
    },
  );
}
