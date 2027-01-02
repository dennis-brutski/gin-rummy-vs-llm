import 'dart:convert';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

import '../bin/src/record_worksheets_command.dart';
import '../bin/src/search_player.dart';
import '../bin/src/worksheet_hand.dart';

List<Card> h(String s) => Card.parseAll(s);
Card c(String s) => Card.parse(s);

/// The hand of the plan's example: seat 0 deals, seat 1 is offered the A♠.
const exampleHand = '3♣ 9♣ 5♦ 10♦ 9♥ 10♥ J♥ Q♥ 8♠ K♠';

/// The start of a hand in which seat 0 holds [mine] and seat 1 [theirs]; the
/// stock gives [draws] first.
GameState start({
  String mine = exampleHand,
  String theirs = '9♠ 2♣ 4♦ 6♥ 8♣ J♣ 3♠ 5♠ 7♦ Q♦',
  String upcard = 'A♠',
  String draws = 'K♦',
  int dealer = 0,
  int handNo = 4,
}) {
  final used = h('$mine $theirs $upcard $draws');
  return GameState.debug(
    seed: 7000000,
    handNo: handNo,
    dealer: dealer,
    turn: 1 - dealer,
    phase: Phase.upcard,
    hands: [h(mine), h(theirs)],
    stock: [
      for (final card in fullDeck())
        if (!used.contains(card)) card,
      ...h(draws).reversed,
    ],
    discardPile: h(upcard),
    scores: const [24, 41],
    handsWon: const [1, 2],
    history: const [],
    takenThisTurn: null,
    lastHand: null,
    finalScores: null,
  );
}

/// What both seats write down when the hand from [s] goes on with [moves].
/// [sheets] and [judged] are by the number of the move.
List<WorksheetHand> play(
  GameState s,
  List<Action> moves, {
  Map<int, JudgedMoves> sheets = const {},
  Map<int, JudgedMoves> judged = const {},
}) {
  final hands = [for (var seat = 0; seat < 2; seat++) WorksheetHand(s, seat)];
  for (final (i, move) in moves.indexed) {
    final after = apply(s, move);
    for (final hand in hands) {
      hand.add(s, move, after, sheet: sheets[i], judge: judged[i]);
    }
    s = after;
  }
  return hands;
}

List<Object?> steps(WorksheetHand hand) => hand.toJson()['steps']! as List;

void main() {
  final aceTaken = [
    TakeUpcard(c('A♠')),
    Discard(c('9♠')),
    const DrawStock(),
    Discard(c('K♠')),
  ];
  final drawSheet = (
    moves: [TakeDiscard(c('9♠')), const DrawStock()],
    chances: [0.59, 0.61],
    forecasts: [(won: 57, gain: 14, loss: 11), (won: 58, gain: 15, loss: 11)],
  );
  final throwSheet = (
    moves: [Discard(c('K♠')), Discard(c('K♦')), Discard(c('8♠'))],
    chances: [0.61, 0.60, 0.58],
    forecasts: [
      (won: 58, gain: 15, loss: 11),
      (won: 57, gain: 15, loss: 11),
      (won: 55, gain: 15, loss: 12),
    ],
  );

  test('a card is its rank and its suit as letters', () {
    expect(h('10♥ A♠ K♦ 2♣').map(cardCode), ['Th', 'As', 'Kd', '2c']);
  });

  test('the example of the plan is written exactly like that', () {
    final [mine, _] = play(
      start(),
      aceTaken,
      sheets: {2: drawSheet, 3: throwSheet},
    );
    expect(mine.hasSheet, isTrue);
    const expected =
        '{"seed":7000000,"hand":4,"seat":0,"scores":[24,41],"steps":['
        '{"saw":["up","As"]},{"saw":["opp","take"]},{"saw":["opp","9s"]},'
        '{"do":["stock"],"sheet":{'
        '"hand":["3c","9c","5d","Td","9h","Th","Jh","Qh","8s","Ks"],'
        '"melds":[["9h","Th","Jh","Qh"]],"holds":["As"],'
        '"moves":[["take"],["stock"]],'
        '"facts":[[26,6,4,0,0,21],[45,5,0,0,0,40]],'
        '"forecasts":[[57,14,11],[58,15,11]],'
        '"chances":[0.59,0.61]}},'
        '{"saw":["+","Kd"]},'
        '{"do":["Ks"],"sheet":{'
        '"hand":["3c","9c","5d","Td","Kd","9h","Th","Jh","Qh","8s","Ks"],'
        '"melds":[["9h","Th","Jh","Qh"]],"holds":["As"],'
        '"moves":[["Ks"],["Kd"],["8s"]],'
        '"facts":[[45,5,2,0,0,40],[45,5,2,0,0,40],[47,6,4,0,0,41]],'
        '"forecasts":[[58,15,11],[57,15,11],[55,15,12]],'
        '"chances":[0.61,0.6,0.58]}}]}';
    expect(jsonEncode(mine.toJson()), expected);
  });

  test('a forecast is the share won and the average of won and lost '
      'points', () {
    expect(forecastOf([10, 25, 0, -7, -8, 12]), (won: 50, gain: 16, loss: 8));
    expect(forecastOf([-7]), (won: 0, gain: 0, loss: 7));
    expect(forecastOf([30, 31]), (won: 100, gain: 31, loss: 0));
  });

  test('a judged sheet also has the facts and chances of its moves', () {
    final judge = (
      moves: [const DrawStock(), TakeDiscard(c('9♠'))],
      chances: [0.5, 0.25],
      forecasts: [(won: 50, gain: 9, loss: 8), (won: 25, gain: 7, loss: 20)],
    );
    final [mine, _] = play(
      start(),
      aceTaken.take(3).toList(),
      sheets: {2: drawSheet},
      judged: {2: judge},
    );
    final sheet = (steps(mine)[3]! as Map)['sheet'] as Map;
    expect(sheet['judge'], {
      'moves': [
        ['stock'],
        ['take'],
      ],
      'facts': [
        [45, 5, 0, 0, 0, 40],
        [26, 6, 4, 0, 0, 21],
      ],
      'forecasts': [
        [50, 9, 8],
        [25, 7, 20],
      ],
      'chances': [0.5, 0.25],
    });
    expect(sheet['chances'], [0.59, 0.61]);
  });

  test('the opponent takes the upcard and throws it later: holds is empty '
      'again', () {
    final [mine, _] = play(
      start(draws: 'K♦ 7♣ K♣'),
      [
        ...aceTaken,
        const DrawStock(),
        Discard(c('A♠')),
        const DrawStock(),
        Discard(c('K♣')),
      ],
      sheets: {
        3: throwSheet,
        7: (
          moves: [Discard(c('K♣')), Discard(c('K♦'))],
          chances: [0.5, 0.4],
          forecasts: [
            (won: 50, gain: 9, loss: 8),
            (won: 40, gain: 9, loss: 8),
          ],
        ),
      },
    );
    final holds = [
      for (final step in steps(mine))
        if ((step! as Map)['sheet'] case final Map<String, Object?> sheet)
          sheet['holds'],
    ];
    expect(holds, [
      ['As'],
      isEmpty,
    ]);
  });

  test('both pass the upcard, then the first draw is from the stock', () {
    final [mine, theirs] = play(start(dealer: 1, handNo: 3), const [
      PassUpcard(),
      PassUpcard(),
      DrawStock(),
    ]);
    expect(steps(mine), [
      {
        'saw': ['up', 'As'],
      },
      {
        'do': ['pass'],
      },
      {
        'saw': ['opp', 'pass'],
      },
      {
        'do': ['stock'],
      },
      {
        'saw': ['+', 'Kd'],
      },
    ]);
    expect(steps(theirs), [
      {
        'saw': ['up', 'As'],
      },
      {
        'saw': ['opp', 'pass'],
      },
      {
        'do': ['pass'],
      },
      {
        'saw': ['opp', 'stock'],
      },
    ]);
    expect((mine.hasSheet, theirs.hasSheet), (false, false));
    // Each seat's own score first.
    expect(mine.toJson()['scores'], [24, 41]);
    expect(theirs.toJson()['scores'], [41, 24]);
  });

  group('the last move', () {
    const melded = 'A♣ 2♣ 3♣ 5♦ 6♦ 7♦ 9♥ 10♥ J♥';
    const theirs = '9♠ 2♦ 4♦ 6♥ 8♣ J♣ 3♠ 5♠ 7♠ Q♦';

    test('the last move of the opponent is left out', () {
      for (final (hand, draw, last, written) in [
        ('$melded 4♠', 'K♦', Knock(c('K♦')), ['knock', 'Kd']),
        ('$melded 4♠', 'Q♥', Gin(c('4♠')), ['gin', '4s']),
        ('$melded 8♥', 'Q♥', const BigGin(), ['gin']),
      ]) {
        final [mine, other] = play(
          start(mine: hand, theirs: theirs, draws: draw, dealer: 1, handNo: 3),
          [const PassUpcard(), const PassUpcard(), const DrawStock(), last],
        );
        expect(steps(mine).last, {'do': written});
        expect(steps(other).last, {
          'saw': ['opp', 'stock'],
        });
      }
    });

    test('also if it ends the hand as a draw', () {
      final s = start();
      final short = GameState.debug(
        seed: s.seed,
        handNo: s.handNo,
        dealer: s.dealer,
        turn: s.turn,
        phase: s.phase,
        hands: s.hands,
        stock: s.stock.sublist(s.stock.length - stockLeftAtDraw),
        discardPile: s.discardPile,
        scores: s.scores,
        handsWon: s.handsWon,
        history: s.history,
        takenThisTurn: null,
        lastHand: null,
        finalScores: null,
      );
      final [mine, theirs] = play(short, aceTaken.take(2).toList());
      expect(steps(mine).last, {
        'saw': ['opp', 'take'],
      });
      expect(steps(theirs).last, {
        'do': ['9s'],
      });
    });
  });

  test('each seat sees only its own drawn cards', () {
    final [mine, theirs] = play(start(draws: 'K♦ 7♣'), [
      ...aceTaken,
      const DrawStock(),
      Discard(c('2♣')),
    ]);
    List<Object?> drawn(WorksheetHand hand) => [
      for (final step in steps(hand))
        if ((step! as Map)['saw'] case ['+', final card]) card,
    ];
    expect(drawn(mine), ['Kd']);
    expect(drawn(theirs), ['7c']);
    expect(jsonEncode(mine.toJson()), isNot(contains('7c')));
    expect(jsonEncode(theirs.toJson()), isNot(contains('Kd')));
  });

  group('a whole game', () {
    /// Compares three moves, or two if there are no more, and likes the last
    /// one it compares best; of all moves, a knock.
    JudgedMoves judge(
      SeatKnowledge seen,
      List<Action> legal, {
      required bool all,
    }) {
      final knock = legal.whereType<Knock>().firstOrNull;
      final moves = all
          ? legal
          : [...legal.take(2), ?knock ?? legal.elementAtOrNull(2)];
      return (
        moves: moves,
        chances: [for (var i = 0; i < moves.length; i++) 0.25 + i / 100],
        forecasts: [for (final _ in moves) (won: 50, gain: 9, loss: 8)],
      );
    }

    List<Map<String, Object?>> read(List<String> lines) => [
      for (final line in lines) jsonDecode(line) as Map<String, Object?>,
    ];
    List<Map<String, Object?>> sheetsOf(WorksheetGame game) => [
      for (final hand in read(game.hands))
        for (final step in hand['steps']! as List)
          if ((step as Map)['sheet'] case final Map<String, Object?> sheet)
            sheet,
    ];

    test('has a line per seat with a sheet, and a position per real '
        'decision', () {
      final game = playWorksheets(5, [judge, judge])!;
      final order = [
        for (final hand in read(game.hands))
          2 * (hand['hand']! as int) + (hand['seat']! as int),
      ];
      expect(order, [...order]..sort());
      expect(order.toSet(), hasLength(order.length));
      expect(sheetsOf(game), hasLength(game.decisions));
      expect(game.positions, hasLength(game.decisions));
      for (final (i, text) in game.positions.indexed) {
        final line = readPositionLine(
          text,
          path: 'positions',
          number: i + 1,
          labels: Labels.valuesAndErrors,
        );
        final compared = judge(
          SeatKnowledge.of(viewFor(line.state, line.state.turn)),
          line.legal,
          all: false,
        ).moves;
        for (final move in line.legal) {
          final at = compared.indexOf(move);
          expect(
            line.values![move.id],
            closeTo(at < 0 ? 25 - 1000 : 25 + at, 1e-9),
          );
        }
        expect(line.stdErrors!.values, everyElement(0));
      }
    });

    test('every third real decision is judged, and only those are '
        'positions', () {
      final game = playWorksheets(5, [judge, judge], judgeEvery: 3)!;
      final sheets = sheetsOf(game);
      final judged = sheets.where((s) => s.containsKey('judge'));
      expect(judged, hasLength(game.decisions ~/ 3));
      expect(game.positions, hasLength(game.decisions ~/ 3));
      for (final position in read(game.positions)) {
        expect(
          (position['values']! as Map).values,
          everyElement(greaterThan(0)),
        );
      }
    });

    test('is left out if a hand has too many moves', () {
      // The longest hand of this game has more than 20 moves.
      expect(playWorksheets(5, [judge, judge]), isNotNull);
      expect(playWorksheets(5, [judge, judge], mostMoves: 20), isNull);

      // The move that ends the longest hand counts too. The seat that made it
      // has a step for every move of the hand.
      final longest = read(playWorksheets(5, [judge, judge])!.hands)
          .map(
            (hand) => (hand['steps']! as List)
                .cast<Map<String, Object?>>()
                .where(
                  (step) =>
                      step.containsKey('do') ||
                      (step['saw']! as List).first == 'opp',
                )
                .length,
          )
          .reduce((a, b) => a > b ? a : b);
      expect(playWorksheets(5, [judge, judge], mostMoves: longest), isNotNull);
      expect(playWorksheets(5, [judge, judge], mostMoves: longest - 1), isNull);
    });
  });
}
