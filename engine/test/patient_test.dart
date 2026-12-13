import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

/// Seat 0 to throw a card from the 11 cards of [hand].
GameState throwing(String hand) {
  final cards = Card.parseAll(hand);
  final rest = [
    for (final c in fullDeck())
      if (!cards.contains(c)) c,
  ];
  return GameState.debug(
    seed: 1,
    handNo: 1,
    dealer: 1,
    turn: 0,
    phase: Phase.discard,
    hands: [cards, rest.sublist(0, 10)],
    stock: rest.sublist(11),
    discardPile: [rest[10]],
    scores: const [0, 0],
    handsWon: const [0, 0],
    history: const [],
    takenThisTurn: null,
    lastHand: null,
    finalScores: null,
  );
}

Future<Action> patientAction(GameState s) async =>
    (await PatientPlayer().decide(viewFor(s, 0), legalActions(s))).action;

void main() {
  test('never knocks in 20 games and otherwise plays as greedy', () async {
    var passedUpKnocks = 0;
    for (var seed = 0; seed < 20; seed++) {
      final patientSeat = seed % 2;
      final positions = <(GameState, List<Action>, Action)>[];
      await playGame(
        patientSeat == 0
            ? [PatientPlayer(), GreedyPlayer()]
            : [GreedyPlayer(), PatientPlayer()],
        seed,
        onDecision: (s, seat, legal, d) {
          if (seat == patientSeat) positions.add((s, legal, d.action));
        },
      );
      for (final (s, legal, played) in positions) {
        expect(played, isNot(isA<Knock>()));
        final greedy = await GreedyPlayer().decide(
          viewFor(s, patientSeat),
          legal,
        );
        if (greedy.action case Knock(:final discard)) {
          passedUpKnocks++;
          expect(played, Discard(discard));
        } else {
          expect(played, greedy.action);
        }
      }
    }
    expect(passedUpKnocks, greaterThan(0));
  });

  test('takes gin', () async {
    final s = throwing('A♥ 2♥ 3♥ 4♥ 6♠ 6♦ 6♣ 10♦ J♦ Q♦ 8♣');
    expect(await patientAction(s), Gin(Card.parse('8♣')));
  });

  test('takes big gin', () async {
    final s = throwing('A♥ 2♥ 3♥ 4♥ 6♠ 6♦ 6♣ 9♦ 10♦ J♦ Q♦');
    expect(await patientAction(s), const BigGin());
  });
}
