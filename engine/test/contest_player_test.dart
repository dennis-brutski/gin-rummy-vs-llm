import 'dart:async';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

import '../bin/src/contest_player.dart';
import '../bin/src/contest_vs_command.dart';

/// Seat 0's position after [history], with [hand] in hand.
PlayerView view(
  String hand,
  Phase phase, {
  List<({int seat, Action action})> history = const [],
  String discards = '',
  Card? taken,
  List<int> scores = const [0, 0],
  int handNo = 1,
}) => PlayerView(
  seat: 0,
  hand: Card.parseAll(hand),
  discardPile: Card.parseAll(discards),
  stockCount: 31,
  history: history,
  scores: scores,
  phase: phase,
  handNo: handNo,
  takenThisTurn: taken,
);

void main() {
  final c = Card.parse;
  const dealt = 'A♣ 2♦ 3♥ 4♠ 5♣ 6♦ 7♥ 8♠ 9♣ 10♦';

  test(
    'tells the bot each event once, in order, and hides stock cards',
    () async {
      final sent = <String>[];
      final replies = ['no', 'discard TD', 'yes'];
      final bot = ContestPlayer('bot', (line) async {
        sent.add(line);
        return replies.removeAt(0);
      });

      final history = <({int seat, Action action})>[];
      var d = await bot.decide(view(dealt, Phase.upcard, discards: 'K♠'), [
        TakeUpcard(c('K♠')),
        const PassUpcard(),
      ]);
      expect(d.action, const PassUpcard());

      history.addAll([
        (seat: 0, action: const PassUpcard()),
        (seat: 1, action: const PassUpcard()),
      ]);
      // Only the stock is left: the contest game does not ask either.
      d = await bot.decide(
        view(dealt, Phase.draw, history: history, discards: 'K♠'),
        [const DrawStock()],
      );
      expect(d.action, const DrawStock());

      history.add((seat: 0, action: const DrawStock()));
      d = await bot.decide(
        view('$dealt Q♥', Phase.discard, history: history, discards: 'K♠'),
        [Discard(c('10♦')), Discard(c('Q♥'))],
      );
      expect(d.action, Discard(c('10♦')));

      history.addAll([
        (seat: 0, action: Discard(c('10♦'))),
        (seat: 1, action: const DrawStock()),
        (seat: 1, action: Discard(c('J♥'))),
      ]);
      d = await bot.decide(
        view(dealt, Phase.draw, history: history, discards: 'K♠ 10♦ J♥'),
        [const DrawStock(), TakeDiscard(c('J♥'))],
      );
      expect(d.action, TakeDiscard(c('J♥')));

      expect(sent, [
        'start 0 0 AC 2D 3H 4S 5C 6D 7H 8S 9C TD;offer KS',
        'draw 0 QH;turn',
        'draw 1 -;discard 1 JH;offer JH',
      ]);
    },
  );

  test('a hand that the opponent opened starts with those events', () async {
    final sent = <String>[];
    final bot = ContestPlayer('bot', (line) async {
      sent.add(line);
      return 'no';
    });
    Future<Decision> decide() => bot.decide(
      view(
        dealt,
        Phase.draw,
        history: [
          (seat: 1, action: TakeUpcard(c('K♠'))),
          (seat: 1, action: Discard(c('J♥'))),
        ],
        discards: 'J♥',
        scores: const [12, 40],
        handNo: 2,
      ),
      [const DrawStock(), TakeDiscard(c('J♥'))],
    );
    // The opponent ended hand 1 before the bot's first move: no scores yet.
    await decide();
    expect(sent.single, startsWith('start 0 1 AC '));
    // Later the scores after the last hand, then who starts this one.
    await decide();
    expect(sent.last, startsWith('scores 12 40;start 0 1 AC '));
    expect(sent.last, endsWith(';draw 1 KS;discard 1 JH;offer JH'));
  });

  test(
    'a knock keeps the melds of the bot; without deadwood it is gin',
    () async {
      Future<Action> reply(String text, List<Action> legal) async {
        final bot = ContestPlayer('bot', (_) async => text);
        return (await bot.decide(view(dealt, Phase.discard), legal)).action;
      }

      expect(
        await reply('knock KD AC 2C 3C/4H 4S 4D', [Knock(c('K♦'))]),
        Knock(
          c('K♦'),
          melds: [Card.parseAll('A♣ 2♣ 3♣'), Card.parseAll('4♥ 4♠ 4♦')],
        ),
      );
      expect(await reply('knock KD AC 2C 3C', [Gin(c('K♦'))]), Gin(c('K♦')));
      expect(() => reply('oops', [Gin(c('K♦'))]), throwsStateError);
    },
  );

  test('an illegal discard loses the game', () async {
    final bot = ContestPlayer('bot', (_) async => 'discard KD');
    await expectLater(
      bot.decide(view(dealt, Phase.discard), [Discard(c('A♣'))]),
      throwsA(isA<ContestForfeit>()),
    );
    for (final players in [
      [_Forfeits(), GreedyPlayer()],
      [GreedyPlayer(), _Forfeits()],
    ]) {
      final record = await playOrForfeit(players, 5);
      expect(record.players[record.winner!], 'greedy');
      expect(evaluate(['greedy', 'forfeits'], [record]).pairs.single.a.wins, 1);
    }
  });

  test('playGame takes a knock with chosen melds', () async {
    // Greedy's moves, with every knock spelled out with its melds.
    final record = await playGame([_Spelled(), GreedyPlayer()], 5);
    expect(record.winner, isNotNull);
  });

  test('two bots of ours: a line per game and the summary', () async {
    // A real sink, which no isolate may be sent, like stdout.
    final written = StreamController<List<int>>();
    final text = written.stream.transform(systemEncoding.decoder).join();
    final sink = IOSink(written);
    final code = await contestVsCommand(
      ['unused', 'greedy', 'random', '4', '5', '2'],
      sink,
      StringBuffer(),
    );
    await sink.close();
    final out = await text;
    expect(code, 0);
    final lines = out.trim().split('\n');
    expect(lines.where((l) => l.startsWith('game ')), hasLength(4));
    expect(out, contains('greedy won '));
  });

  test('contest rules: big gin becomes a plain gin, the rest stays', () async {
    final legal = [const BigGin(), Discard(c('A♣')), Gin(c('4♣'))];
    for (final (chosen, played) in [
      (const BigGin(), Gin(c('4♣'))),
      (Discard(c('A♣')), Discard(c('A♣'))),
    ]) {
      final player = ContestRules('mine', _Always(chosen));
      expect(player.name, 'mine');
      expect(
        (await player.decide(view(dealt, Phase.discard), legal)).action,
        played,
      );
    }
  });

  test('counts the wins of a bot whose own name is shorter', () async {
    final out = StringBuffer();
    const net = 'net:test/net/tiny.json';
    await contestVsCommand(
      ['unused', net, 'random', '2', '5', '1'],
      out,
      StringBuffer(),
    );
    expect(RegExp(RegExp.escape('$net won ')).hasMatch('$out'), isTrue);
    final wins = [
      for (final m in RegExp(r'won (\d) of 2').allMatches('$out'))
        int.parse(m[1]!),
    ];
    expect(wins.reduce((a, b) => a + b), 2);
  });

  test('wrong arguments print the usage and exit with 64', () async {
    for (final args in [
      <String>[],
      ['dir', 'greedy', 'random', '4', '5'],
      ['dir', 'greedy', 'random', '3', '5', '2'],
      ['dir', 'greedy', 'random', '4', '5', '0'],
      ['dir', 'greedy', 'gredy', '4', '5', '2'],
      ['dir', 'greedy', 'greedy', '4', '5', '2'],
    ]) {
      final err = StringBuffer();
      expect(await contestVsCommand(args, StringBuffer(), err), 64);
      expect('$err', contains('usage:'), reason: '$args');
    }
  });
}

final class _Spelled implements Player {
  final _greedy = GreedyPlayer();

  @override
  String get name => 'spelled';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    final d = await _greedy.decide(view, legal);
    if (d.action case Knock(:final discard)) {
      final rest = [...view.hand]..remove(discard);
      return Decision(Knock(discard, melds: bestMelds(rest).melds));
    }
    return d;
  }
}

final class _Always implements Player {
  _Always(this.action);

  final Action action;

  @override
  String get name => 'always';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      Decision(action);
}

final class _Forfeits implements Player {
  @override
  String get name => 'forfeits';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) =>
      throw ContestForfeit(name, 'discard KD');
}
