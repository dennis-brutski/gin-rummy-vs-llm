import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

import '../bin/src/net_layout_command.dart';

/// Every order of the suits.
List<List<int>> _orders() => [
  for (var a = 0; a < 4; a++)
    for (var b = 0; b < 4; b++)
      for (var c = 0; c < 4; c++)
        if ({a, b, c}.length == 3) [a, b, c, 6 - a - b - c],
];

/// [x] with its suits swapped as the layout says: in each block with a number
/// per card, suit `i` gets the numbers of suit `order[i]`. Careful's move is
/// one of the outputs, so its block moves like them.
Float64List _swapped(Float64List x, List<int> order) {
  final y = Float64List.fromList(x);
  void swap(int start) {
    for (var suit = 0; suit < 4; suit++) {
      for (var rank = 0; rank < 13; rank++) {
        y[start + suit * 13 + rank] = x[start + order[suit] * 13 + rank];
      }
    }
  }

  for (final block in NetInput.all) {
    if (block.perCard) swap(block.start);
  }
  for (final block in NetOutput.all) {
    if (block.perCard) swap(NetInput.carefulMove.start + block.start);
  }
  return y;
}

void main() {
  test('the blocks follow each other and fill the inputs and outputs', () {
    for (final (blocks, size) in [
      (NetInput.all, netInputs),
      (NetOutput.all, netOutputs),
      (GuessInput.all, guessInputs),
      (DealInput.all, dealInputs),
    ]) {
      var at = 0;
      for (final block in blocks) {
        expect(block.start, at, reason: block.name);
        if (block.perCard) expect(block.length, 52, reason: block.name);
        at += block.length;
      }
      expect(at, size);
      expect({for (final b in blocks) b.name}, hasLength(blocks.length));
    }
    expect(NetInput.carefulMove.length, netOutputs);
  });

  test('train/net/layout.json is this layout', () {
    expect(
      File('../train/net/layout.json').readAsStringSync(),
      netLayoutJson(),
      reason:
          'write it again: dart run bin/net_layout.dart '
          '../train/net/layout.json',
    );
    final json = jsonDecode(netLayoutJson()) as Map;
    expect((json['inputs'] as List)[8], {
      'name': 'stock',
      'start': 317,
      'length': 1,
      'per_card': false,
    });
    expect((json['outputs'] as List)[4], {
      'name': 'knock',
      'start': 55,
      'length': 52,
      'per_card': true,
    });
  });

  test('the command writes the layout, or prints its usage', () async {
    final dir = Directory.systemTemp.createTempSync('net_layout');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/layout.json';
    final err = StringBuffer();
    expect(await netLayoutCommand([path], StringBuffer(), err), 0);
    expect(File(path).readAsStringSync(), netLayoutJson());
    expect(await netLayoutCommand([], StringBuffer(), err), 64);
    expect('$err', contains('usage: dart run bin/net_layout.dart'));
  });

  test(
    'a position with its suits swapped has its per-card blocks moved',
    () async {
      // This decision fills every block with a number per card, and Careful's
      // best move there, a discard, is alone at the top: no order of the suits
      // changes it.
      final states = <GameState>[];
      await playGame(
        [GreedyPlayer(), CarefulPlayer()],
        4,
        onDecision: (before, _, _, _) => states.add(before),
      );
      final s = states[94];
      final legal = legalActions(s);
      final view = viewFor(s, s.turn);
      final x = netFeatures(view, legal);
      for (final block in NetInput.all.where((b) => b.perCard)) {
        expect(
          x.sublist(block.start, block.start + block.length),
          contains(isNot(0)),
          reason: block.name,
        );
      }
      expect(
        CarefulPlayer(readsOpponent: false).decideNow(view, legal).action,
        isA<Discard>(),
      );

      for (final order in _orders()) {
        // The cards of suit order[i] become those of suit i.
        Card card(Card c) =>
            Card(c.rank, Suit.values[order.indexOf(c.suit.index)]);
        Action move(Action a) => switch (a) {
          TakeDiscard(card: final c) => TakeDiscard(card(c)),
          TakeUpcard(card: final c) => TakeUpcard(card(c)),
          Discard(card: final c) => Discard(card(c)),
          Knock(discard: final c) => Knock(card(c)),
          Gin(discard: final c) => Gin(card(c)),
          DrawStock() || PassUpcard() || BigGin() => a,
        };
        final swapped = PlayerView(
          seat: view.seat,
          hand: [for (final c in view.hand) card(c)],
          discardPile: [for (final c in view.discardPile) card(c)],
          stockCount: view.stockCount,
          history: [
            for (final m in view.history)
              (seat: m.seat, action: move(m.action)),
          ],
          scores: view.scores,
          phase: view.phase,
          handNo: view.handNo,
          takenThisTurn: card(view.takenThisTurn!),
        );
        expect(
          netFeatures(swapped, [for (final a in legal) move(a)]),
          _swapped(x, order),
          reason: '$order',
        );
      }
    },
  );
}
