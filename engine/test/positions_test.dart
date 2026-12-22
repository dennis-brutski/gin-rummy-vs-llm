import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

import '../bin/src/positions_command.dart';

/// What the command wrote and its exit code.
typedef CommandResult = ({int exitCode, String stdout, String stderr});

Future<CommandResult> run(List<String> args) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final code = await positionsCommand(args, out, err);
  return (exitCode: code, stdout: '$out', stderr: '$err');
}

/// `selectTraining` over the candidates of seeds 1 on, until [count] are kept.
Future<List<(GameState, List<Action>)>> selectedFromSeed1(int count) async {
  final candidates = <(GameState, List<Action>)>[];
  for (var seed = 1; ; seed++) {
    candidates.addAll(await trainingCandidates(seed));
    if (candidates.length < count) continue;
    final kept = selectTraining(candidates, count);
    if (kept.length == count) return kept;
  }
}

const teacherKeys = ['teacher', 'values', 'std_errors'];

String withoutKeys(String line, List<String> keys) {
  final map = jsonDecode(line) as Map<String, Object?>;
  for (final k in keys) {
    map.remove(k);
  }
  return jsonEncode(map);
}

Player botNamed(String name) => switch (name) {
  'careful' => CarefulPlayer(),
  'patient' => PatientPlayer(),
  _ => throw ArgumentError(name),
};

void main() {
  test('actionFromId reads every id back', () async {
    var checked = 0;
    for (var seed = 1; seed <= 5; seed++) {
      await playGame(
        [RandomPlayer(seed), RandomPlayer(seed + 1000)],
        seed,
        onDecision: (_, _, legal, _) {
          for (final a in legal) {
            expect(actionFromId(a.id), a, reason: a.id);
            checked++;
          }
        },
      );
    }
    expect(checked, greaterThan(1000));
    expect(() => actionFromId('nope'), throwsFormatException);
  });

  test('a line reads back to its position', () async {
    final lines = [
      for (var seed = 1; seed <= 3; seed++)
        for (final (s, legal) in await trainingCandidates(seed))
          positionJson(
            s,
            legal,
            teacher: (seed) => TeacherPlayer(seed: seed, deals: 2),
          ),
      for (var seed = 9000000; seed <= 9000004; seed++)
        await positionLine(seed),
    ];
    expect(lines.length, greaterThanOrEqualTo(20));
    for (final line in lines) {
      final decoded = jsonDecode(line) as Map<String, Object?>;
      final s = readPositionLine(line, path: 'f', number: 1).state;
      final legal = [for (final id in decoded['legal'] as List) '$id'];
      expect([for (final a in legalActions(s)) a.id], legal);
      expect(
        positionJson(s, [for (final id in legal) actionFromId(id)]),
        withoutKeys(line, teacherKeys),
      );
    }
  });

  test('pairings', () {
    List<String> names(int seed) => [
      for (final p in trainingPlayers(seed)) p.name,
    ];
    expect(names(4), ['careful', 'patient']);
    expect(names(5), ['patient', 'careful']);
    expect(names(6), ['careful', 'careful']);
    expect(names(7), ['careful', 'careful']);
  });

  test('candidates', () async {
    for (var seed = 1; seed <= 20; seed++) {
      final candidates = await trainingCandidates(seed);
      expect(candidates, isNotEmpty);
      expect(candidates.length, lessThanOrEqualTo(8));
      for (final (s, legal) in candidates) {
        expect(legal.length, greaterThanOrEqualTo(2));
        expect(legal, legalActions(s));
        expect(s.seed, seed);
      }
    }
  });

  test('player candidates', () async {
    for (var seed = 1; seed <= 20; seed++) {
      final candidates = await playerCandidates(RandomPlayer(1), seed);
      final seat = (seed ~/ 2) % 2;
      // The same game, replayed with the opponent the seed calls for: every
      // candidate must be one of RandomPlayer's decisions there, in order.
      final opponent = seed.isEven ? CarefulPlayer() : PatientPlayer();
      final random = RandomPlayer(1);
      final own = <String>[];
      await playGame(
        seat == 0 ? [random, opponent] : [opponent, random],
        seed,
        onDecision: (before, turn, legal, _) {
          if (turn == seat && legal.length >= 2) {
            own.add(positionJson(before, legal));
          }
        },
      );
      expect(candidates, isNotEmpty, reason: 'seed $seed');
      expect(candidates.length, lessThanOrEqualTo(8));
      var from = 0;
      for (final (s, legal) in candidates) {
        expect(legal.length, greaterThanOrEqualTo(2));
        expect(legal, legalActions(s));
        expect(s.seed, seed);
        expect(s.turn, seat, reason: 'seed $seed');
        final at = own.indexOf(positionJson(s, legal), from);
        expect(at, greaterThanOrEqualTo(from), reason: 'seed $seed');
        from = at + 1;
      }
    }
  });

  test('checkTrainingSeed', () {
    checkTrainingSeed(8999999);
    expect(
      () => checkTrainingSeed(9000000),
      throwsA(
        isA<ArgumentError>().having(
          (e) => '${e.message}',
          'message',
          contains('9000000'),
        ),
      ),
    );
  });

  test('random moves', () async {
    var decisions = 0;
    var differ = 0;
    for (var seed = 1; seed <= 50; seed++) {
      final players = trainingPlayers(seed);
      final bots = [for (final p in players) botNamed(p.name)];
      final played = <(int, PlayerView, List<Action>, Action)>[];
      await playGame(
        players,
        seed,
        onDecision: (before, seat, legal, d) {
          if (legal.length >= 2) {
            played.add((seat, viewFor(before, seat), legal, d.action));
          }
        },
      );
      for (final (seat, view, legal, action) in played) {
        decisions++;
        if ((await bots[seat].decide(view, legal)).action != action) differ++;
      }
    }
    expect(differ / decisions, inInclusiveRange(0.05, 0.15));
  });

  test('selection', () async {
    final kept = await selectedFromSeed1(200);
    expect(kept.length, 200);
    expect(
      kept.where((p) => offersKnockOrGin(p.$2)).length,
      greaterThanOrEqualTo(40),
    );
    final views = {
      for (final (s, legal) in kept)
        withoutKeys(positionJson(s, legal), ['seed']),
    };
    expect(views.length, 200);
  });

  test('selectTraining keeps a fifth for knock or gin', () {
    final s = newGame(1);
    final plain = (s, legalActions(s));
    final knockState = GameState.debug(
      seed: 1,
      handNo: 1,
      dealer: 1,
      turn: 0,
      phase: Phase.discard,
      hands: [
        Card.parseAll('A♠ 2♠ 3♠ 4♥ 5♥ 6♥ 7♦ 8♦ 9♦ 2♣ K♣'),
        Card.parseAll('A♣ 3♣ 4♣ 5♣ 6♣ 7♣ 8♣ 9♣ 10♣ J♣'),
      ],
      stock: Card.parseAll('A♥ 2♥ 3♥'),
      discardPile: const [],
      scores: const [0, 0],
      handsWon: const [0, 0],
      history: const [],
      takenThisTurn: null,
      lastHand: null,
      finalScores: null,
    );
    final knock = (knockState, legalActions(knockState));
    expect(offersKnockOrGin(plain.$2), isFalse);
    expect(offersKnockOrGin(knock.$2), isTrue);

    // A different view each: plain positions from different games.
    final plains = [
      for (var seed = 1; seed <= 10; seed++)
        (newGame(seed), legalActions(newGame(seed))),
    ];
    // 10 wanted: at most 8 without a knock, duplicates dropped.
    final kept = selectTraining([plain, plain, ...plains, knock, knock], 10);
    expect(kept.length, 9);
    expect(kept.where((p) => !offersKnockOrGin(p.$2)).length, 8);
    expect(kept.last, knock);
    expect(kept.first, plain);
  });

  // own_positions.dart writes kept positions after each game and relies on this.
  test('selectTraining never drops a position it kept from fewer candidates',
      () async {
    final candidates = <(GameState, List<Action>)>[];
    var earlier = <(GameState, List<Action>)>[];
    for (var seed = 1; seed <= 30; seed++) {
      candidates.addAll(await trainingCandidates(seed));
      final kept = selectTraining(candidates, 40);
      expect(kept.take(earlier.length), earlier);
      earlier = kept;
    }
    expect(earlier.length, 40);
  });

  test('same file for any number of jobs', () async {
    final dir = await Directory.systemTemp.createTemp('positions');
    addTearDown(() => dir.delete(recursive: true));
    final expected = [
      for (final (s, legal) in await selectedFromSeed1(40))
        positionJson(
          s,
          legal,
          teacher: (seed) => TeacherPlayer(seed: seed, deals: 2),
        ),
    ];
    for (final jobs in [1, 4]) {
      final file = File('${dir.path}/$jobs.jsonl');
      final r = await run([
        '--set', 'train', '--count', '40', '--seed', '1', '--teacher', '2', //
        '--jobs', '$jobs', '--out', file.path,
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(await file.readAsLines(), expected);
      expect(r.stderr, contains('40 positions'));
    }
  });

  test('seeds are kept apart', () async {
    final dir = await Directory.systemTemp.createTemp('positions');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/out.jsonl');
    for (final args in [
      ['--set', 'train', '--seed', '9000000'],
      ['--set', 'eval', '--seed', '1'],
      ['--set', 'eval', '--seed', '9999999', '--count', '2'],
      ['--set', 'nope'],
    ]) {
      final r = await run([...args, '--out', file.path]);
      expect(r.exitCode, 64, reason: '$args');
      expect(r.stderr, contains('usage: dart run bin/positions.dart'));
      expect(file.existsSync(), isFalse);
    }
    final r = await run([
      '--set', 'train', '--seed', '8999999', '--count', '50', //
      '--out', file.path,
    ]);
    expect(r.exitCode, 1);
    expect(r.stderr, contains('9000000'));
    expect(file.existsSync(), isFalse);
  });
}
