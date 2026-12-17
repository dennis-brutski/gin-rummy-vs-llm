import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/hand_arrangement.dart';
import 'package:gin_app/src/game/human_player.dart';
import 'package:gin_app/src/game/table_session.dart';
import 'package:gin_engine/gin_engine.dart';

/// A bot that passes the upcard, draws from the stock and discards its first
/// legal card.
class _ScriptedBot implements Player {
  @override
  String get name => 'scripted';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      Decision(
        legal.firstWhere(
          (a) => a is PassUpcard || a is DrawStock,
          orElse: () => legal.whereType<Discard>().first,
        ),
      );
}

/// The questions the session asked, answered with [knockAnswer] and
/// [ginAnswer]; while [hold] is set, answers wait for it.
class _Asks {
  final knocks = <KnockQuestion>[];
  var gins = 0;
  MeldResult? Function(KnockQuestion q) knockAnswer = (_) => null;
  bool? ginAnswer;
  Completer<void>? hold;

  Future<MeldResult?> knock(KnockQuestion q) async {
    knocks.add(q);
    final h = hold;
    if (h != null) await h.future;
    return knockAnswer(q);
  }

  Future<bool?> gin() async {
    gins++;
    final h = hold;
    if (h != null) await h.future;
    return ginAnswer;
  }
}

typedef _Position = ({int seed, List<String> ids, Action end});

final _positions = <String, Future<_Position>>{};

/// A position from Greedy self-play where seat 0 is to discard and [pick]
/// accepts one of its legal actions; that action is [_Position.end].
Future<_Position> _position(
  String name,
  Action? Function(GameState s, List<Action> legal) pick,
) => _positions[name] ??= () async {
  for (var seed = 1; seed < 5000; seed++) {
    var s = newGame(seed);
    final bots = [GreedyPlayer(), GreedyPlayer()];
    while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
      final legal = legalActions(s);
      if (s.turn == 0 && s.phase == Phase.discard) {
        final end = pick(s, legal);
        if (end != null) {
          return (
            seed: seed,
            ids: [for (final h in s.history) h.action.id],
            end: end,
          );
        }
      }
      final d = await bots[s.turn].decide(viewFor(s, s.turn), legal);
      s = apply(s, d.action);
    }
  }
  throw StateError('no position $name');
}();

/// The ways to knock when seat 0 discards [discard] in [s].
List<MeldResult> _ways(GameState s, Card discard) => [
  for (final w in meldChoices([
    for (final c in s.hands[0])
      if (c != discard) c,
  ]))
    if (w.deadwoodPoints <= 10) w,
];

/// May knock with some cards but not others, and cannot go gin.
Future<_Position> _knockPosition() => _position('knock', (s, legal) {
  if (legal.any((a) => a is Gin || a is BigGin)) return null;
  final knocks = legal.whereType<Knock>();
  if (knocks.isEmpty) return null;
  final plain = legal.whereType<Discard>().where(
    (d) => !legal.contains(Knock(d.card)) && d.card != s.takenThisTurn,
  );
  return plain.isEmpty ? null : knocks.first;
});

/// A knock with more than one way to lay down the rest, and no gin.
Future<_Position> _choiceKnock() => _position('choice', (s, legal) {
  if (legal.any((a) => a is Gin || a is BigGin)) return null;
  for (final k in legal.whereType<Knock>()) {
    final ways = _ways(s, k.discard);
    if (ways.length > 1 && ways[1].deadwoodPoints != ways[0].deadwoodPoints) {
      return k;
    }
  }
  return null;
});

/// A knock with exactly one way, and no gin.
Future<_Position> _oneWayKnock() => _position('one way', (s, legal) {
  if (legal.any((a) => a is Gin || a is BigGin)) return null;
  for (final k in legal.whereType<Knock>()) {
    if (_ways(s, k.discard).length == 1) return k;
  }
  return null;
});

/// A gin (not big gin) by discarding a card not taken this turn, next to a
/// plain discard that is no gin.
Future<_Position> _ginPosition() => _position('gin', (s, legal) {
  if (legal.any((a) => a is BigGin)) return null;
  final gin = legal.whereType<Gin>().where(
    (g) => g.discard != s.takenThisTurn && legal.contains(Discard(g.discard)),
  );
  final plain = legal.whereType<Discard>().where(
    (d) => !legal.contains(Gin(d.card)) && d.card != s.takenThisTurn,
  );
  return gin.isEmpty || plain.isEmpty ? null : gin.first;
});

/// The ids of a game of [seed] played by [moves], each picking the next
/// action from the legal ones.
List<String> _ids(
  int seed,
  List<Action Function(GameState s, List<Action> legal)> moves,
) {
  var s = newGame(seed);
  final ids = <String>[];
  for (final m in moves) {
    final a = m(s, legalActions(s));
    ids.add(a.id);
    s = apply(s, a);
  }
  return ids;
}

Action _pass(GameState s, List<Action> legal) => const PassUpcard();
Action _stock(GameState s, List<Action> legal) => const DrawStock();
Action _firstDiscard(GameState s, List<Action> legal) =>
    legal.whereType<Discard>().first;
Action _takeDiscard(GameState s, List<Action> legal) =>
    legal.firstWhere((a) => a is TakeDiscard || a is TakeUpcard);

GameController _controller({
  int seed = 1,
  List<String> replay = const [],
  bool humanFirst = true,
}) {
  final human = SeatInfo(name: 'You', kind: 'human', player: HumanPlayer());
  final bot = SeatInfo(name: 'greedy', kind: 'bot', player: _ScriptedBot());
  final c = GameController(
    seats: humanFirst ? [human, bot] : [bot, human],
    seed: seed,
    store: MemoryGameStore(),
    replay: replay,
  );
  addTearDown(c.dispose);
  return c;
}

TableSession _session(GameController c, [_Asks? asks]) {
  final a = asks ?? _Asks();
  final s = TableSession(
    controller: c,
    label: (name) => name == 'greedy' ? 'Greedy bot' : name,
    askKnock: a.knock,
    askPassGin: a.gin,
  );
  addTearDown(s.dispose);
  return s;
}

/// A started session at [p], seat 0 to discard.
Future<(GameController, TableSession)> _at(_Position p, [_Asks? asks]) async {
  final c = _controller(seed: p.seed, replay: p.ids);
  final s = _session(c, asks);
  await c.start();
  return (c, s);
}

TableAction _action(TableSession s, String label) =>
    s.actions.singleWhere((a) => a.label == label);

List<String> _labels(TableSession s) => [for (final a in s.actions) a.label];

Action _lastOf(GameController c, int seat) =>
    c.state.history.lastWhere((h) => h.seat == seat).action;

void main() {
  group('arrangement and selection', () {
    test('starts sorted with nothing selected', () async {
      final c = _controller();
      final s = _session(c);
      await c.start();
      expect(s.arrangement, HandArrangement.sorted(c.state.hands[0]));
      expect(s.selected, isNull);
      expect(s.moving, isFalse);
    });

    test('the human may sit in seat 1', () async {
      final c = _controller(humanFirst: false, replay: const ['pass']);
      final s = _session(c);
      await c.start();
      expect(s.arrangement, HandArrangement.sorted(c.state.hands[1]));
      expect(_labels(s), ['Take ${c.state.discardPile.last}', 'Pass']);
      expect(
        s.status,
        'Greedy bot passed. Your turn: take the upcard or pass.',
      );
    });

    test('a tap selects a card, a second tap on it lets go', () async {
      final c = _controller();
      final s = _session(c);
      final card = s.arrangement.cards.first;
      s.tap(card);
      expect(s.selected, card);
      s.tap(card);
      expect(s.selected, isNull);
    });

    test('Move, then a tap on another card puts the card after it', () async {
      final c = _controller();
      final s = _session(c);
      await c.start();
      final cards = s.arrangement.cards;
      final card = cards.first;
      final target = cards.last;
      s.tap(card);
      expect(_labels(s), ['Move']);
      await _action(s, 'Move').run!();
      expect(s.moving, isTrue);
      expect(s.status, 'Tap the card that $card should follow.');
      expect(_labels(s), ['Cancel', 'Start a new group']);

      s.tap(target);
      final g = s.arrangement.groups.firstWhere((g) => g.contains(target));
      expect(g[g.indexOf(target) + 1], card);
      expect(s.moving, isFalse);
      expect(s.selected, isNull);
      expect(s.status, isNot(contains('should follow')));
      expect(c.state.history, isEmpty);
    });

    test('Move, then a tap on the same card keeps it selected', () async {
      final c = _controller();
      final s = _session(c);
      final card = s.arrangement.cards.first;
      final before = s.arrangement;
      s.tap(card);
      await _action(s, 'Move').run!();
      s.tap(card);
      expect(s.moving, isFalse);
      expect(s.selected, card);
      expect(s.arrangement, before);
    });

    test('Cancel ends the move and changes nothing', () async {
      final c = _controller();
      final s = _session(c);
      final before = s.arrangement;
      final card = before.cards.first;
      s.tap(card);
      await _action(s, 'Move').run!();
      await _action(s, 'Cancel').run!();
      expect(s.moving, isFalse);
      expect(s.selected, card);
      expect(s.arrangement, before);
      expect(_labels(s), ['Move']);
    });

    test('Start a new group puts the card last, alone', () async {
      final c = _controller();
      final s = _session(c);
      final card = s.arrangement.cards.first;
      s.tap(card);
      await _action(s, 'Move').run!();
      await _action(s, 'Start a new group').run!();
      expect(s.arrangement.groups.last, [card]);
      expect(s.selected, isNull);
      expect(s.moving, isFalse);
    });

    test('move puts a card beside another and ends a move', () async {
      final c = _controller();
      final s = _session(c);
      final cards = s.arrangement.cards;
      s.tap(cards.first);
      await _action(s, 'Move').run!();
      s.move(cards[2], beside: cards[1], after: true);
      expect(
        s.arrangement,
        HandArrangement.sorted(c.state.hands[0])
            .move(cards[2], beside: cards[1], after: true),
      );
      expect(s.moving, isFalse);
    });

    test('move ignores a card not in the hand', () async {
      final c = _controller();
      final s = _session(c);
      final before = s.arrangement;
      final away = fullDeck().firstWhere((x) => !before.cards.contains(x));
      s.move(away, beside: before.cards.first, after: true);
      s.move(before.cards.first, beside: away, after: true);
      expect(s.arrangement, before);
    });

    test('sort shows the next way to group the hand', () async {
      final c = _controller();
      final s = _session(c);
      final before = s.arrangement;
      s.sort();
      expect(s.arrangement, before.sortNext());
    });

    test('a drawn card ends the selection and is last and fresh', () async {
      final c = _controller();
      final s = _session(c);
      await c.start();
      await _action(s, 'Pass').run!();
      await pumpEventQueue();
      expect(c.state.phase, Phase.draw);
      final before = s.arrangement.groups;
      s.tap(s.arrangement.cards.first);
      s.onStock!();
      await pumpEventQueue();
      final drawn = c.state.hands[0].last;
      expect(s.selected, isNull);
      expect(s.arrangement.fresh, drawn);
      expect(s.arrangement.groups.take(before.length), before);
      expect(s.arrangement.groups.last, [drawn]);
    });

    test('a new hand while a card is selected starts sorted', () async {
      final p = await _knockPosition();
      final (c, s) = await _at(p);
      final knock = p.end as Knock;
      final other = s.arrangement.cards.firstWhere((x) => x != knock.discard);
      s.tap(other);
      await _action(s, 'Move').run!();
      s.tap(knock.discard);
      s.tap(other);
      c.act(knock);
      await pumpEventQueue();
      final handNo = c.state.handNo;
      unawaited(c.nextHand());
      await pumpEventQueue();
      expect(c.state.handNo, handNo + 1);
      expect(s.arrangement, HandArrangement.sorted(c.state.hands[0]));
      expect(s.selected, isNull);
      expect(s.moving, isFalse);
    });

    test('tells its listeners when the game moves', () async {
      final c = _controller();
      final s = _session(c);
      var told = 0;
      s.addListener(() => told++);
      await c.start();
      expect(told, greaterThan(0));
    });
  });

  group('actions', () {
    test('the upcard offers Take, primary, and Pass', () async {
      final c = _controller();
      final s = _session(c);
      await c.start();
      final up = c.state.discardPile.last;
      expect(_labels(s), ['Take $up', 'Pass']);
      expect(_action(s, 'Take $up').primary, isTrue);
      expect(_action(s, 'Pass').primary, isFalse);
      expect(s.actions.any((a) => a.pinned), isFalse);
      await _action(s, 'Take $up').run!();
      await pumpEventQueue();
      expect(c.state.hands[0], contains(up));
    });

    test('the draw offers the discard, primary, then the stock', () async {
      final ids = _ids(1, [
        _pass,
        _pass,
        _stock,
        _firstDiscard,
        _stock,
        _firstDiscard,
      ]);
      final c = _controller(replay: ids);
      final s = _session(c);
      await c.start();
      final top = c.state.discardPile.last;
      expect(_labels(s), ['Take $top', 'Draw from stock']);
      expect(s.onStock, isNotNull);
      expect(s.onDiscardPile, isNotNull);
      s.onDiscardPile!();
      await pumpEventQueue();
      expect(c.state.hands[0], contains(top));
    });

    test('nothing to do while the opponent is to play', () async {
      final c = _controller(replay: const ['pass']);
      final s = _session(c);
      expect(s.actions, isEmpty);
      expect(s.onStock, isNull);
      expect(s.onDiscardPile, isNull);
      expect(s.hint, isNull);
      s.tap(s.arrangement.cards.first);
      expect(_labels(s), ['Move']);
    });

    test('a plain card offers Discard, primary and pinned', () async {
      final p = await _knockPosition();
      final (c, s) = await _at(p);
      final legal = c.humanLegal;
      final plain = legal
          .whereType<Discard>()
          .map((d) => d.card)
          .firstWhere(
            (x) => !legal.contains(Knock(x)) && x != c.state.takenThisTurn,
          );
      s.tap(plain);
      expect(_labels(s), ['Move', 'Discard $plain']);
      final discard = s.actions.last;
      expect((discard.primary, discard.pinned), (true, true));
      await discard.run!();
      await pumpEventQueue();
      expect(_lastOf(c, 0), Discard(plain));
    });

    test('Discard keeps its slot when a knock is possible', () async {
      final p = await _knockPosition();
      final (_, s) = await _at(p);
      final knock = p.end as Knock;
      s.tap(knock.discard);
      expect(_labels(s), ['Move', 'Knock', 'Discard ${knock.discard}']);
      final k = _action(s, 'Knock');
      expect((k.primary, k.pinned), (false, false));
      final discard = s.actions.last;
      expect((discard.primary, discard.pinned), (true, true));
    });

    test('Discard with only a knock possible does not ask', () async {
      final p = await _knockPosition();
      final asks = _Asks();
      final (c, s) = await _at(p, asks);
      final knock = p.end as Knock;
      s.tap(knock.discard);
      await _action(s, 'Discard ${knock.discard}').run!();
      await pumpEventQueue();
      expect(asks.gins, 0);
      expect(_lastOf(c, 0), Discard(knock.discard));
    });

    test('Gin takes the primary, pinned slot', () async {
      final p = await _ginPosition();
      final (c, s) = await _at(p);
      final gin = p.end as Gin;
      s.tap(gin.discard);
      expect(_labels(s), ['Move', 'Discard ${gin.discard}', 'Gin']);
      final g = s.actions.last;
      expect((g.primary, g.pinned), (true, true));
      final d = _action(s, 'Discard ${gin.discard}');
      expect((d.primary, d.pinned), (false, false));
      await g.run!();
      await pumpEventQueue();
      expect(_lastOf(c, 0), gin);
    });

    test('the card taken this turn is kept: no discard', () async {
      final c = _controller();
      final s = _session(c);
      await c.start();
      final up = c.state.discardPile.last;
      await _action(s, 'Take $up').run!();
      await pumpEventQueue();
      s.tap(up);
      expect(_labels(s), ['Move', 'Keep it this turn']);
      final keep = s.actions.last;
      expect(keep.run, isNull);
      expect((keep.primary, keep.pinned), (false, true));
    });

    test('the hint asks for a discard while one is legal', () async {
      final c = _controller();
      final s = _session(c);
      await c.start();
      expect(s.hint, isNull);
      await _action(s, 'Take ${c.state.discardPile.last}').run!();
      await pumpEventQueue();
      expect(s.hint, 'Tap a card to discard or move it');
    });
  });

  group('gin warning', () {
    test('Discard of a gin card asks; no answer changes nothing', () async {
      final p = await _ginPosition();
      final asks = _Asks();
      final (c, s) = await _at(p, asks);
      final gin = p.end as Gin;
      final before = c.state;
      s.tap(gin.discard);
      await _action(s, 'Discard ${gin.discard}').run!();
      await pumpEventQueue();
      expect(asks.gins, 1);
      expect(c.state, same(before));
      expect(c.humanLegal, isNotEmpty);
    });

    test(
      'choosing Discard plays the discard, and the opponent moves',
      () async {
        final p = await _ginPosition();
        final asks = _Asks()..ginAnswer = false;
        final (c, s) = await _at(p, asks);
        final gin = p.end as Gin;
        s.tap(gin.discard);
        await _action(s, 'Discard ${gin.discard}').run!();
        await pumpEventQueue();
        expect(_lastOf(c, 0), Discard(gin.discard));
        expect(c.state.history.last.seat, 1);
      },
    );

    test('choosing Gin goes gin', () async {
      final p = await _ginPosition();
      final asks = _Asks()..ginAnswer = true;
      final (c, s) = await _at(p, asks);
      final gin = p.end as Gin;
      s.tap(gin.discard);
      await _action(s, 'Discard ${gin.discard}').run!();
      await pumpEventQueue();
      expect(_lastOf(c, 0), gin);
      expect(c.state.phase, anyOf(Phase.handOver, Phase.gameOver));
    });

    test('a second Discard while asking asks no more', () async {
      final p = await _ginPosition();
      final asks = _Asks()
        ..ginAnswer = false
        ..hold = Completer();
      final (c, s) = await _at(p, asks);
      final gin = p.end as Gin;
      final before = c.state.history.length;
      s.tap(gin.discard);
      final run = _action(s, 'Discard ${gin.discard}').run!;
      final first = run();
      await run();
      expect(asks.gins, 1);
      asks.hold!.complete();
      await first;
      await pumpEventQueue();
      expect(
        [
          for (final h in c.state.history.skip(before))
            if (h.seat == 0) h.action,
        ],
        [Discard(gin.discard)],
      );
    });

    test('a gin card dropped on the discard pile asks first', () async {
      final p = await _ginPosition();
      final asks = _Asks()..ginAnswer = false;
      final (c, s) = await _at(p, asks);
      final gin = p.end as Gin;
      await s.dropOnDiscard(gin.discard);
      await pumpEventQueue();
      expect(asks.gins, 1);
      expect(_lastOf(c, 0), Discard(gin.discard));
    });
  });

  group('drop on the discard pile', () {
    test('discards the card', () async {
      final c = _controller(replay: const ['pass', 'pass', 'draw stock']);
      final s = _session(c);
      await c.start();
      final card = c.state.hands[0].first;
      await s.dropOnDiscard(card);
      await pumpEventQueue();
      expect(_lastOf(c, 0), Discard(card));
    });

    test('in the draw phase changes nothing', () async {
      final c = _controller(replay: const ['pass', 'pass']);
      final s = _session(c);
      await c.start();
      final before = c.state;
      final shown = s.arrangement;
      await s.dropOnDiscard(shown.cards.first);
      await pumpEventQueue();
      expect(c.state, same(before));
      expect(s.arrangement, shown);
    });

    test('of the card taken this turn changes nothing', () async {
      final c = _controller();
      final s = _session(c);
      await c.start();
      final up = c.state.discardPile.last;
      await _action(s, 'Take $up').run!();
      await pumpEventQueue();
      final before = c.state;
      await s.dropOnDiscard(up);
      await pumpEventQueue();
      expect(c.state, same(before));
    });
  });

  group('knock', () {
    test('with one way knocks without asking', () async {
      final p = await _oneWayKnock();
      final asks = _Asks();
      final (c, s) = await _at(p, asks);
      final knock = p.end as Knock;
      s.tap(knock.discard);
      await _action(s, 'Knock').run!();
      await pumpEventQueue();
      expect(asks.knocks, isEmpty);
      expect(c.state.history.last.action.id, knock.id);
    });

    test(
      'with a choice asks with the ways, the table and the cards seen',
      () async {
        final p = await _choiceKnock();
        final asks = _Asks();
        final (c, s) = await _at(p, asks);
        final knock = p.end as Knock;
        final before = c.state;
        s.tap(knock.discard);
        await _action(s, 'Knock').run!();
        expect(asks.knocks, hasLength(1));
        final q = asks.knocks.single;
        String text(List<MeldResult> ways) =>
            [for (final w in ways) '${w.melds} ${w.deadwood}'].join(' / ');
        expect(text(q.choices), text(_ways(before, knock.discard)));
        expect(q.seen, {...before.hands[0], ...before.discardPile});
        expect(q.onTable, [
          for (final g in s.arrangement.groups)
            if (g.where((x) => x != knock.discard).toList() case final m
                when isMeld(m))
              m,
        ]);
        // No answer changes nothing.
        await pumpEventQueue();
        expect(c.state, same(before));
        expect(c.humanLegal, isNotEmpty);
      },
    );

    test('the chosen way is laid down', () async {
      final p = await _choiceKnock();
      final asks = _Asks()..knockAnswer = (q) => q.choices[1];
      final (c, s) = await _at(p, asks);
      final knock = p.end as Knock;
      final ways = _ways(c.state, knock.discard);
      s.tap(knock.discard);
      await _action(s, 'Knock').run!();
      await pumpEventQueue();
      expect(
        c.state.history.last.action.id,
        Knock(knock.discard, melds: ways[1].melds).id,
      );
    });

    test('a second Knock while asking asks no more', () async {
      final p = await _choiceKnock();
      final asks = _Asks()..hold = Completer();
      final (_, s) = await _at(p, asks);
      final knock = p.end as Knock;
      s.tap(knock.discard);
      final run = _action(s, 'Knock').run!;
      final first = run();
      await run();
      expect(asks.knocks, hasLength(1));
      asks.hold!.complete();
      await first;
    });
  });

  group('status', () {
    test('your turn: the upcard, the draw and the discard', () async {
      final c = _controller();
      final s = _session(c);
      await c.start();
      expect(s.status, 'Your turn: take the upcard or pass.');
      await _action(s, 'Pass').run!();
      await pumpEventQueue();
      expect(s.status, 'Greedy bot passed. Your turn: draw a card.');
      s.onStock!();
      await pumpEventQueue();
      expect(s.status, 'Your turn: discard a card.');
    });

    test('the opponent to play', () {
      final c = _controller(replay: const ['pass']);
      final s = _session(c);
      expect(s.status, 'Greedy bot to play.');
    });

    test('names the card the opponent took from the discard', () async {
      final ids = _ids(1, [
        _pass,
        _pass,
        _stock,
        _firstDiscard,
        _takeDiscard,
        _firstDiscard,
      ]);
      final c = _controller(replay: ids);
      final s = _session(c);
      await c.start();
      final taken = c.state.history[3].action as Discard;
      final discarded = c.state.discardPile.last;
      expect(
        s.status,
        'Greedy bot took ${taken.card} from the discard and discarded '
        '$discarded. Your turn: draw a card.',
      );
    });

    test('says the opponent took the upcard', () async {
      final up = newGame(1).discardPile.last;
      final ids = _ids(1, [_pass, _takeDiscard, _firstDiscard]);
      final c = _controller(replay: ids);
      final s = _session(c);
      await c.start();
      final discarded = c.state.discardPile.last;
      expect(
        s.status,
        'Greedy bot took $up from the discard and discarded $discarded. '
        'Your turn: draw a card.',
      );
    });

    test('says the opponent drew from the stock, not which card', () async {
      final ids = _ids(1, [
        _pass,
        _pass,
        _stock,
        _firstDiscard,
        _stock,
        _firstDiscard,
      ]);
      final c = _controller(replay: ids);
      final s = _session(c);
      await c.start();
      final discarded = c.state.discardPile.last;
      expect(
        s.status,
        'Greedy bot drew from the stock and discarded $discarded. '
        'Your turn: draw a card.',
      );
    });

    test('hand over', () async {
      final p = await _oneWayKnock();
      final (c, s) = await _at(p);
      c.act(p.end);
      await pumpEventQueue();
      expect(s.status, 'Hand over.');
    });
  });
}
