import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/net_asset.dart';
import 'package:gin_engine/gin_engine.dart';

import 'support/positions.dart';

/// Checks that the fixed positions of `support/positions.dart` are still what
/// they say: an engine change that breaks one fails here first.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(NetAsset.neuralBot.load);

  for (final (name, p) in [
    ('knockPosition', knockPosition),
    ('knockChoicePosition', knockChoicePosition),
    ('neuralKnockChoicePosition', neuralKnockChoicePosition),
    ('ginPosition', ginPosition),
  ]) {
    test('$name: seat 0 is to discard', () {
      expect(p.state.turn, 0);
      expect(p.state.phase, Phase.discard);
    });
  }

  test('knockPosition: some cards knock, the first in one way, no gin', () {
    final s = knockPosition.state;
    final legal = legalActions(s);
    final knocks = legal.whereType<Knock>();
    expect(knocks, isNotEmpty);
    expect(knockWays(s, knocks.first.discard), hasLength(1));
    expect(
      legal.whereType<Discard>().where(
        (d) => !legal.contains(Knock(d.card)) && d.card != s.takenThisTurn,
      ),
      isNotEmpty,
    );
    expect(legal.where((a) => a is Gin || a is BigGin), isEmpty);
  });

  test('knockChoicePosition: a knock with a choice of melds, no gin', () {
    final s = knockChoicePosition.state;
    final ways = knockWays(s, choiceKnock(s).discard);
    expect(ways.length, greaterThan(1));
    expect(ways[1].deadwoodPoints, isNot(ways[0].deadwoodPoints));
    expect(legalActions(s).where((a) => a is Gin || a is BigGin), isEmpty);
  });

  test('knockChoicePosition: seat 1 moves as Greedy', () async {
    for (final step in replaySteps(
      knockChoicePosition.seed,
      knockChoicePosition.actions,
    )!) {
      final before = step.before;
      if (before == null || before.turn != 1) continue;
      final d = await GreedyPlayer().decide(
        viewFor(before, 1),
        legalActions(before),
      );
      expect(d.action.id, step.action!.id);
    }
  });

  test('neuralKnockChoicePosition: a knock with a choice of melds, no gin', () {
    final s = neuralKnockChoicePosition.state;
    expect(knockWays(s, choiceKnock(s).discard).length, greaterThan(1));
    expect(legalActions(s).where((a) => a is Gin || a is BigGin), isEmpty);
  });

  test('neuralKnockChoicePosition: seat 1 moves as the Neural bot', () {
    final bot = newNeuralPlayer();
    for (final step in replaySteps(
      neuralKnockChoicePosition.seed,
      neuralKnockChoicePosition.actions,
    )!) {
      final before = step.before;
      if (before == null || before.turn != 1) continue;
      final d = bot.decideNow(viewFor(before, 1), legalActions(before));
      expect(d.action.id, step.action!.id);
    }
  });

  test('ginPosition: gin with some cards, also as a plain discard', () {
    final s = ginPosition.state;
    final legal = legalActions(s);
    final gin = legal.whereType<Gin>().first.discard;
    expect(gin, isNot(s.takenThisTurn));
    expect(legal, contains(Discard(gin)));
    expect(legal.whereType<BigGin>(), isEmpty);
    expect(
      legal.whereType<Discard>().where(
        (d) => !legal.contains(Gin(d.card)) && d.card != s.takenThisTurn,
      ),
      isNotEmpty,
    );
  });

  test('twoWaysSeed: the first hand has a second way, with more deadwood', () {
    final ways = meldChoices(newGame(twoWaysSeed).hands[0]);
    expect(ways, hasLength(2));
    expect(ways[1].deadwoodPoints, greaterThan(ways[0].deadwoodPoints));
  });

  test('the ended hands end as they say', () {
    for (final (p, kind, undercut) in [
      (knockedHand, EndKind.knock, false),
      (undercutHand, EndKind.knock, true),
      (ginHand, EndKind.gin, false),
    ]) {
      expect(p.state.phase, Phase.handOver);
      expect(p.state.handNo, 1);
      final r = p.state.lastHand!;
      expect((r.kind, r.undercut), (kind, undercut));
    }
    expect(undercutHand.state.lastHand!.points, greaterThan(25));
  });

  test('greedyGame is a whole game of Greedy, with hands for both', () async {
    final ids = <String>[];
    final record = await playGame(
      [GreedyPlayer(), GreedyPlayer()],
      greedyGame.seed,
      onDecision: (_, _, _, d) => ids.add(d.action.id),
    );
    expect(greedyGame.actions, ids);
    expect(greedyGame.state.phase, Phase.gameOver);
    expect({for (final h in record.handResults) h.winner}, {0, 1});
  });

  test('greedyFirstHand ends hand 1 after two turns from the stock', () {
    expect(greedyFirstHand.state.phase, Phase.handOver);
    expect(greedyFirstHand.state.handNo, 1);
    expect(greedyFirstHand.state.lastHand!.winner, isNotNull);
    final ids = greedyFirstHand.actions;
    expect(ids[ids.length - 4], 'draw stock');
    expect(ids[ids.length - 2], 'draw stock');
  });
}
