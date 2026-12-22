import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/human_player.dart';
import 'package:gin_app/src/game/table_insights.dart';
import 'package:gin_app/src/settings.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart' show AnswerMode;

import 'support/fake_pacing.dart';
import 'support/fixed_net.dart';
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
  NetPlayer Function()? neuralBot,
}) {
  final i = TableInsights(
    controller: c,
    settings: settings,
    guessWeights: (weights ?? _FakeWeights()).call,
    neuralBot: neuralBot ?? FixedNet({}).call,
  );
  addTearDown(i.dispose);
  return i;
}

/// A Neural bot of one layer of random weights: its chances depend on
/// everything it is shown.
NetPlayer _randomNet() {
  final random = Random(1);
  Float64List numbers(int n) => Float64List.fromList([
    for (var i = 0; i < n; i++) random.nextDouble() - 0.5,
  ]);
  return NetPlayer.withWeights(
    NetWeights([
      (w: numbers(netInputs * netOutputs), b: numbers(netOutputs)),
    ]),
  );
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

  group("the Neural bot's chances", () {
    test('are there at once, for every legal move, from your view, after '
        'every move', () async {
      final c = await _controller();
      final bot = _randomNet();
      final i = _insights(
        c,
        Settings(showNeuralMoves: true),
        neuralBot: () => bot,
      );
      void expectChances() {
        final (view, legal) = (viewFor(c.state, 0), c.humanLegal);
        final shown = i.moveChances!;
        final chances = bot.chances(view, legal);
        expect(shown.chances, {for (final a in legal) a: chances[a.id]});
        expect(shown.move, bot.decideNow(view, legal).action);
      }

      expect(c.humanLegal, hasLength(2));
      expectChances();
      await _act(c, const PassUpcard());
      // After two passes there is only the stock to draw from.
      expect(c.humanLegal, [const DrawStock()]);
      expectChances();
      await _act(c, const DrawStock());
      expect(c.humanLegal, hasLength(greaterThan(2)));
      expectChances();
    });

    test('are worked out once per state, by one bot', () async {
      final net = FixedNet({});
      final c = await _controller();
      final settings = Settings(showNeuralMoves: true);
      final i = _insights(c, settings, neuralBot: net.call);
      final first = i.moveChances;
      expect(first, isNotNull);
      c.setSpeed(2); // Tells the listeners; the state stays.
      settings.mode = AnswerMode.score;
      expect(i.moveChances, same(first));

      await _act(c, const PassUpcard());
      expect(i.moveChances, isNot(same(first)));
      expect(net.made, 1);
    });

    test("are gone on the opponent's turn", () async {
      final gate = Completer<void>();
      final c = await _controller(
        null,
        GatedPlayer(ScriptedPlayer(), gate: gate),
      );
      final i = _insights(c, Settings(showNeuralMoves: true));
      expect(i.moveChances, isNotNull);
      await _act(c, const PassUpcard());
      expect(c.state.turn, 1);
      expect(i.moveChances, isNull);
    });

    test('while off, there are none and no bot is made; switching it on or '
        'off applies at once, and tells', () async {
      final net = FixedNet({});
      final c = await _controller(knockPosition);
      final settings = Settings();
      final i = _insights(c, settings, neuralBot: net.call);
      var told = 0;
      i.addListener(() => told++);
      expect(i.moveChances, isNull);
      await _act(c, c.humanLegal.whereType<Discard>().first);
      expect(c.humanLegal, isNotEmpty);
      expect(i.moveChances, isNull);
      expect(net.made, 0);

      told = 0;
      settings.showNeuralMoves = true;
      expect(told, 1);
      expect(i.moveChances, isNotNull);
      settings.showNeuralMoves = false;
      expect(told, 2);
      expect(i.moveChances, isNull);
    });

    test('are gone once the hand is over', () async {
      final c = await _controller(ginPosition);
      final i = _insights(c, Settings(showNeuralMoves: true));
      expect(i.moveChances, isNotNull);
      await _act(c, c.humanLegal.whereType<Gin>().first);
      expect(c.state.phase, anyOf(Phase.handOver, Phase.gameOver));
      expect(i.moveChances, isNull);
    });
  });

  test(
    'once disposed, it follows nothing and drops what is still to come',
    () async {
      final loading = Completer<NetWeights>();
      final net = FixedNet({});
      final c = await _controller();
      final settings = Settings(showGuess: true, showNeuralMoves: true);
      TableInsights(
        controller: c,
        settings: settings,
        guessWeights: () => loading.future,
        neuralBot: net.call,
      ).dispose();

      // A told listener after dispose would throw.
      loading.complete(_net);
      settings.mode = AnswerMode.score;
      await _act(c, const PassUpcard());
      expect(net.made, 0);
    },
  );
}
