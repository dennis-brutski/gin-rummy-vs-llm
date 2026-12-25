import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

import '../bin/src/evaluate_command.dart';
import '../bin/src/positions_command.dart';
import '../bin/src/simulate_command.dart';
import 'look_ahead/net_files.dart';
import 'look_ahead/nets.dart';

HandResult hand(
  EndKind kind,
  int winner,
  int points, {
  bool undercut = false,
}) => HandResult(
  kind: kind,
  winner: winner,
  points: points,
  undercut: undercut,
  knocker: undercut ? 1 - winner : winner,
  knockerMelds: null,
  defenderMelds: null,
  laidOff: const [],
);

GameRecord game(
  List<String> players,
  int? winner,
  List<int> finalScores,
  List<HandResult> hands,
) => GameRecord(
  seed: 1,
  players: players,
  winner: winner,
  finalScores: finalScores,
  hands: hands.length,
  handResults: hands,
);

/// [wins] games won by a and [losses] by b.
List<GameRecord> score(int wins, int losses) => [
  for (var i = 0; i < wins + losses; i++)
    game(['a', 'b'], i < wins ? 0 : 1, [0, 0], const []),
];

/// [games] by side, whoever is called [a] as side A.
List<SeriesRecord> bySide(String a, List<GameRecord> games) => [
  for (final r in games)
    SeriesRecord(SeriesGame(r.seed, seatOfA: r.players.indexOf(a)), r),
];

const commands = {
  'evaluate': evaluateCommand,
  'positions': positionsCommand,
  'simulate': simulateCommand,
};

/// What a command wrote and its exit code.
typedef CommandResult = ({int exitCode, String stdout, String stderr});

Future<CommandResult> run(String command, List<String> args) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final code = await commands[command]!(args, out, err);
  return (exitCode: code, stdout: '$out', stderr: '$err');
}

void main() {
  group('evaluate', () {
    final games = [
      // a in seat 0 wins: a gin, a drawn hand, a knock.
      game(['a', 'b'], 0, [250, 40], [
        hand(EndKind.gin, 0, 60),
        HandResult.drawn,
        hand(EndKind.knock, 0, 41),
      ]),
      // Swapped: a in seat 1 wins; b undercuts once, a makes big gin.
      game(['b', 'a'], 1, [61, 231], [
        hand(EndKind.knock, 0, 36, undercut: true),
        hand(EndKind.bigGin, 1, 101),
      ]),
      // Swapped: b wins with gin; a undercuts.
      game(['b', 'a'], 0, [225, 30], [
        hand(EndKind.gin, 0, 70),
        hand(EndKind.knock, 1, 30, undercut: true),
        hand(EndKind.gin, 0, 35),
      ]),
      // Hit maxHands: no winner.
      game(['a', 'b'], null, [9, 4], [
        hand(EndKind.knock, 0, 9),
        hand(EndKind.knock, 1, 4),
      ]),
    ];

    test('counts each side of a pair', () {
      final pair = evaluate(['a', 'b'], [bySide('a', games)]).pairs.single;

      expect(pair.a.player, 'a');
      expect(pair.a.games, 4);
      expect(pair.a.wins, 2);
      expect(pair.a.winRate, 0.5);
      expect(pair.a.averagePoints, 130); // (250 + 231 + 30 + 9) / 4
      expect(pair.a.ginShare, 0.2); // 2 of 10 hands
      expect(pair.a.undercutShare, 0.1);

      expect(pair.b.player, 'b');
      expect(pair.b.games, 4);
      expect(pair.b.wins, 1);
      expect(pair.b.winRate, 0.25);
      expect(pair.b.averagePoints, 82.5); // (40 + 61 + 225 + 4) / 4
      expect(pair.b.ginShare, 0.2);
      expect(pair.b.undercutShare, 0.1);
    });

    test('counts the hands each side won and the drawn hands', () {
      final pair = evaluate(['a', 'b'], [bySide('a', games)]).pairs.single;

      expect(pair.a.hands, 10);
      expect(pair.a.drawnHands, 1);
      expect(pair.a.handWins, 5); // 2 + 1 + 1 + 1
      expect(pair.b.drawnHands, 1);
      expect(pair.b.handWins, 4); // 0 + 1 + 2 + 1
    });

    test('gives the 95% Wilson interval of hands won over decided hands', () {
      // a wins 50 hands, b wins 50, 20 are drawn: 50 of 100 decided.
      final hands = [
        for (var i = 0; i < 50; i++) hand(EndKind.knock, 0, 10),
        for (var i = 0; i < 50; i++) hand(EndKind.knock, 1, 10),
        for (var i = 0; i < 20; i++) HandResult.drawn,
      ];
      final a = evaluate(
        ['a', 'b'],
        [
          bySide('a', [
            game(['a', 'b'], 0, [100, 0], hands),
          ]),
        ],
      ).pairs.single.a;
      expect(a.handWins, 50);
      expect(a.drawnHands, 20);
      expect(a.handWinRate, 0.5);
      expect(a.handInterval.lo, closeTo(0.404, 0.001));
      expect(a.handInterval.hi, closeTo(0.596, 0.001));
    });

    test('gives the 95% Wilson interval of the win rate', () {
      final a = evaluate(
        ['a', 'b'],
        [bySide('a', score(50, 50))],
      ).pairs.single.a;
      expect(a.interval.lo, closeTo(0.404, 0.001));
      expect(a.interval.hi, closeTo(0.596, 0.001));
    });

    test('beats is false when the interval includes 50%', () {
      // 59 of 100: 49.2% to 68.1%; 60 of 100: 50.2% to 69.1%.
      expect(
        evaluate(['a', 'b'], [bySide('a', score(59, 41))]).pairs.single.a.beats,
        isFalse,
      );
      final won = evaluate(['a', 'b'], [bySide('a', score(60, 40))]);
      expect(won.pairs.single.a.beats, isTrue);
      expect(won.pairs.single.b.beats, isFalse);
      expect(won.opponentsBeaten, {'a': 1, 'b': 0});
    });

    test('keeps the pairs apart and counts the opponents each bot beats', () {
      GameRecord won(String winner, String loser) =>
          game([loser, winner], 1, [0, 200], const []);
      final result = evaluate(
        ['a', 'b', 'c'],
        [
          bySide('a', [for (var i = 0; i < 20; i++) won('a', 'b')]),
          bySide('a', [for (var i = 0; i < 20; i++) won('a', 'c')]),
          bySide('b', [
            for (var i = 0; i < 20; i++)
              i.isEven ? won('b', 'c') : won('c', 'b'),
          ]),
        ],
      );
      expect(
        [for (final p in result.pairs) (p.a.player, p.b.player, p.a.wins)],
        [('a', 'b', 20), ('a', 'c', 20), ('b', 'c', 10)],
      );
      expect(result.opponentsBeaten, {'a': 2, 'b': 0, 'c': 0});
    });
  });

  group('positionLine', () {
    for (final seed in [9000000, 9000001, 9000002]) {
      test('gives a whole, legal position for seed $seed', () async {
        final line = await positionLine(seed);
        expect(line, isNot(contains('\n')));
        final p = jsonDecode(line) as Map<String, dynamic>;
        expect(p.keys, [
          'seed', 'hand_no', 'dealer', 'turn', 'phase', 'hands', 'stock', //
          'discard_pile', 'scores', 'hands_won', 'history', 'taken_this_turn',
          'legal', 'greedy',
        ]);
        expect(p['seed'], seed);

        List<Card> cards(Object? texts) => [
          for (final t in texts! as List) Card.parse(t as String),
        ];
        final hands = [for (final h in p['hands'] as List) cards(h)];
        final stock = cards(p['stock']);
        final pile = cards(p['discard_pile']);
        expect({...hands[0], ...hands[1], ...stock, ...pile}, hasLength(52));
        expect(
          hands[0].length + hands[1].length + stock.length + pile.length,
          52,
        );

        final taken = p['taken_this_turn'] as String?;
        final s = GameState.debug(
          seed: seed,
          handNo: p['hand_no'] as int,
          dealer: p['dealer'] as int,
          turn: p['turn'] as int,
          phase: Phase.values.byName(p['phase'] as String),
          hands: hands,
          stock: stock,
          discardPile: pile,
          scores: (p['scores'] as List).cast<int>(),
          handsWon: (p['hands_won'] as List).cast<int>(),
          history: [
            for (final m in p['history'] as List)
              (
                seat: (m as Map)['seat'] as int,
                // Only passes matter to what is legal.
                action: m['action'] == 'pass'
                    ? const PassUpcard()
                    : const DrawStock(),
              ),
          ],
          takenThisTurn: taken == null ? null : Card.parse(taken),
          lastHand: null,
          finalScores: null,
        );
        final legal = [for (final a in legalActions(s)) a.id];
        expect(p['legal'], legal);
        expect(legal.length, greaterThanOrEqualTo(2));
        expect(legal, contains(p['greedy']));
        final greedy = await GreedyPlayer().decide(
          viewFor(s, s.turn),
          legalActions(s),
        );
        expect(p['greedy'], greedy.action.id);
      });
    }

    test('the same seed gives the same line', () async {
      expect(await positionLine(9000003), await positionLine(9000003));
    });
  });

  test('a position line with Teacher values', () async {
    final plain = jsonDecode(await positionLine(9000000)) as Map;
    final line = await positionLine(
      9000000,
      teacher: (seed) => TeacherPlayer(seed: seed, deals: 5),
    );
    final p = jsonDecode(line) as Map<String, dynamic>;
    final legal = (p['legal'] as List).cast<String>();
    expect(p.keys, [...plain.keys, 'teacher', 'values', 'std_errors']);
    expect({...p}..removeWhere((key, _) => !plain.containsKey(key)), plain);
    expect(legal, contains(p['teacher']));
    for (final key in ['values', 'std_errors']) {
      expect((p[key] as Map).keys, legal);
      expect((p[key] as Map).values, everyElement(isA<num>()));
    }
  });

  group('commands', () {
    // The one test that starts a script: main hands its arguments to the
    // command and passes its output and exit code through.
    test('the evaluate script runs the command', () async {
      const args = [
        '--players', 'greedy,random', '--games', '2', '--seed', '1', //
        '--jobs', '2',
      ];
      const wrong = ['--players', 'greedy'];
      final [ok, bad] = await Future.wait([
        for (final a in [args, wrong])
          Process.run(Platform.resolvedExecutable, ['bin/evaluate.dart', ...a]),
      ]);
      final expected = await run('evaluate', args);
      expect(ok.exitCode, 0, reason: '${ok.stderr}');
      expect(expected.stdout, contains('greedy – random, 2 games'));
      expect(ok.stdout, expected.stdout);
      expect(ok.stderr, matches(RegExp(r'^(game \d of 2 done · .*\n){2}$')));
      expect(bad.exitCode, 64);
      expect(bad.stdout, '');
      expect(bad.stderr, (await run('evaluate', wrong)).stderr);
      expect(bad.stderr, contains('usage: dart run bin/evaluate.dart'));
    });

    // The numbers of the fixed runs come from the code before the tools shared
    // one game series.
    test('evaluate prints the numbers of a fixed run', () async {
      final r = await run('evaluate', [
        '--players', 'greedy,careful,random', '--games', '5', //
        '--seed', '1', '--jobs', '2',
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(r.stdout, '''
greedy – careful, 5 games
  greedy   wins 20.0% [3.6–62.4]  avg points 188  gin 0.0%  undercut 0.0%
  careful  wins 80.0% [37.6–96.4]  avg points 271  gin 7.7%  undercut 10.3%
greedy – random, 5 games
  greedy   wins 100.0% [56.6–100.0]  avg points 289  gin 6.7%  undercut 0.0%
  random   wins 0.0% [0.0–43.4]  avg points 17  gin 0.0%  undercut 0.0%
careful – random, 5 games
  careful  wins 100.0% [56.6–100.0]  avg points 268  gin 45.5%  undercut 0.0%
  random   wins 0.0% [0.0–43.4]  avg points 12  gin 0.0%  undercut 0.0%
opponents beaten
  greedy   1 of 2
  careful  1 of 2
  random   0 of 2
''');
      expect(
        [for (final line in r.stderr.trim().split('\n')) line.split(' · ')[1]],
        unorderedEquals([
          'greedy beat careful 433–218',
          'careful beat greedy 276–153',
          'careful beat greedy 304–137',
          'careful beat greedy 301–216',
          'careful beat greedy 256–0',
          'greedy beat random 261–0',
          'greedy beat random 327–0',
          'greedy beat random 314–86',
          'greedy beat random 291–0',
          'greedy beat random 251–0',
          'careful beat random 260–0',
          'careful beat random 304–0',
          'careful beat random 279–0',
          'careful beat random 228–0',
          'careful beat random 268–58',
        ]),
      );
    });

    test('evaluate plays a network from its weights', () async {
      const net = 'net:test/net/tiny.json';
      final r = await run('evaluate', [
        '--players', '$net,random', '--games', '4', '--seed', '5', //
        '--jobs', '2',
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(r.stdout, '''
$net – random, 4 games
  $net  wins 25.0% [4.6–69.9]  avg points 92  gin 0.0%  undercut 0.0%
  random                  wins 75.0% [30.1–95.4]  avg points 234  gin 0.0%  undercut 0.0%
opponents beaten
  $net  0 of 1
  random                  0 of 1
''');
      expect(
        [for (final line in r.stderr.trim().split('\n')) line.split(' · ')[1]],
        unorderedEquals([
          'random beat $net 295–69',
          'random beat $net 252–0',
          '$net beat random 299–71',
          'random beat $net 316–0',
        ]),
      );
    });

    test('simulate prints and logs the numbers of a fixed run', () async {
      final dir = await Directory.systemTemp.createTemp('simulate');
      addTearDown(() => dir.delete(recursive: true));
      final log = File('${dir.path}/games.jsonl');
      final r = await run('simulate', [
        '--p0', 'greedy', '--p1', 'careful', '--games', '5', //
        '--seed', '1', '--out', log.path,
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(r.stdout, '''
greedy   wins 1/5  20.0% [3.6–62.4]  avg points 188
careful  wins 4/5  80.0% [37.6–96.4]  avg points 271
''');
      expect(log.readAsStringSync(), '''
{"seed":1,"players":["greedy","careful"],"winner":0,"finalScores":[433,218],"hands":14}
{"seed":2,"players":["careful","greedy"],"winner":0,"finalScores":[276,153],"hands":7}
{"seed":3,"players":["greedy","careful"],"winner":1,"finalScores":[137,304],"hands":7}
{"seed":4,"players":["careful","greedy"],"winner":0,"finalScores":[301,216],"hands":9}
{"seed":5,"players":["greedy","careful"],"winner":1,"finalScores":[0,256],"hands":2}
''');
    });

    test('simulate tells two players of the same name apart', () async {
      final r = await run('simulate', [
        '--p0', 'greedy', '--p1', 'greedy', '--games', '3', '--seed', '7', //
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(r.stdout, '''
greedy(p0)  wins 2/3  66.7% [20.8–93.9]  avg points 265
greedy(p1)  wins 1/3  33.3% [6.1–79.2]  avg points 136
''');
    });

    test('evaluate prints the same for any number of jobs', () async {
      Future<String> output(int jobs) async {
        final r = await run('evaluate', [
          '--players', 'greedy,careful,random', '--games', '5', //
          '--seed', '1', '--jobs', '$jobs',
        ]);
        expect(r.exitCode, 0, reason: r.stderr);
        return r.stdout;
      }

      final one = await output(1);
      expect(one, contains('careful'));
      expect(await output(4), one);
    });

    test('evaluate writes a progress line per game across all jobs', () async {
      const args = [
        '--players', 'greedy,random', '--games', '4', '--seed', '1', //
        '--jobs', '2',
      ];
      final r = await run('evaluate', args);
      expect(r.exitCode, 0, reason: r.stderr);
      final lines = r.stderr.trimRight().split('\n');
      expect(lines, hasLength(4));
      for (final (i, line) in lines.indexed) {
        expect(
          line,
          matches(
            RegExp(
              '^game ${i + 1} of 4 done · '
              r'(greedy beat random|random beat greedy) \d+–\d+ · '
              r'(\d+ h )?(\d+ min )?\d+ s so far · '
              r'about ((\d+ h )?\d+ min|\d+ s) left$',
            ),
          ),
        );
      }
      expect(
        r.stdout,
        (await run('evaluate', [...args.take(6), '--jobs', '1'])).stdout,
      );
      expect(r.stdout, startsWith('greedy – random, 4 games\n'));
    });

    test('evaluate tells Teachers with different settings apart', () async {
      final r = await run('evaluate', [
        '--players', 'teacher:2,teacher:3:1,random', '--games', '1', //
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(r.stdout, contains('teacher:2 – teacher:3:1, 1 games'));
      expect(r.stdout, contains('teacher:3:1 – random, 1 games'));
    });

    test('evaluate plays the bot that looks ahead, from its files', () async {
      final dir = Directory.systemTemp.createTempSync('evaluate_net_search');
      addTearDown(() => dir.deleteSync(recursive: true));
      // Plays as Careful would, so that the game is short.
      final net = writeJsonNet(
        '${dir.path}/net.json',
        fixedNet(netInputs, netOutputs, {}, {
          for (var o = 0; o < netOutputs; o++)
            (o, NetInput.carefulMove.start + o): 5,
        }),
      );
      final dealing = writeBinaryNet(
        '${dir.path}/dealing.bin',
        randomNet(dealInputs, dealOutputs, 2),
      );
      final name = 'net-search:$net:$dealing:2:4';
      final out = StringBuffer();
      final err = StringBuffer();
      final code = await evaluateCommand(
        ['--players', '$name,greedy', '--games', '1', '--jobs', '1'],
        out,
        err,
      );
      expect(code, 0, reason: '$err');
      expect('$out', startsWith('$name – greedy, 1 games\n'));
      expect('$err', startsWith('game 1 of 1 done · '));
    });

    test('positions with --teacher, the same for any number of jobs', () async {
      final dir = await Directory.systemTemp.createTemp('positions');
      addTearDown(() => dir.delete(recursive: true));
      for (final jobs in [1, 4]) {
        final file = File('${dir.path}/$jobs.jsonl');
        final r = await run('positions', [
          '--count', '10', '--seed', '9000000', '--teacher', '5', //
          '--jobs', '$jobs', '--out', file.path,
        ]);
        expect(r.exitCode, 0, reason: r.stderr);
        expect(await file.readAsLines(), [
          for (var i = 0; i < 10; i++)
            await positionLine(
              9000000 + i,
              teacher: (seed) => TeacherPlayer(seed: seed, deals: 5),
            ),
        ]);
      }
    });

    test('wrong Teacher settings print the usage and exit with 64', () async {
      for (final (command, args) in [
        ('evaluate', ['--players', 'greedy,teacher:x']),
        ('simulate', ['--p0', 'greedy', '--p1', 'teacher:1']),
        ('positions', ['--out', 'x', '--teacher', '1']),
        ('positions', ['--out', 'x', '--teacher', 'x']),
        ('positions', ['--out', 'x', '--jobs', '0']),
      ]) {
        final r = await run(command, args);
        expect(r.exitCode, 64, reason: '$command $args');
        expect(r.stderr, contains('usage: dart run bin/$command.dart'));
      }
    });

    test('wrong arguments print the usage and exit with 64', () async {
      for (final (command, args) in [
        ('evaluate', <String>[]),
        ('evaluate', ['--players', 'greedy']),
        ('evaluate', ['--players', 'greedy,greedy']),
        ('evaluate', ['--players', 'greedy,nope']),
        ('evaluate', ['--players', 'greedy,random', '--jobs', '0']),
        ('evaluate', ['--players', 'greedy,random', '--games', 'x']),
        ('evaluate', ['--players', 'greedy,random', '--nope', '1']),
        ('positions', ['--count', '1']),
        ('positions', ['--count', '0', '--out', 'x']),
        ('simulate', ['--p0', 'greedy', '--p1', 'nope']),
      ]) {
        final r = await run(command, args);
        expect(r.exitCode, 64, reason: '$command $args');
        expect(r.stderr, contains('usage: dart run bin/$command.dart'));
      }
    });

    test('positions writes one line per seed', () async {
      final dir = await Directory.systemTemp.createTemp('positions');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/positions.jsonl');
      final r = await run('positions', [
        '--count', '3', '--seed', '9000000', '--out', file.path, //
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(await file.readAsLines(), [
        for (var i = 0; i < 3; i++) await positionLine(9000000 + i),
      ]);
    });
  });
}
