import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

import '../bin/src/own_positions_command.dart';

/// What the command wrote and its exit code.
typedef CommandResult = ({int exitCode, String stdout, String stderr});

Future<CommandResult> run(List<String> args) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final code = await ownPositionsCommand(args, out, err);
  return (exitCode: code, stdout: '$out', stderr: '$err');
}

List<String> _cards(List<Card> cards) => [for (final c in cards) '$c'];

/// The fields own_positions.dart reads of a `type: decision` record of the
/// decision log (llm/lib/src/decision_log.dart), for [before] with [legal].
Map<String, Object?> _record(GameState before, List<Action> legal) => {
  'type': 'decision',
  'hand_no': before.handNo,
  'turn': before.history.length,
  'phase': before.phase.name,
  'seat': before.turn,
  'view': {
    'history': [
      for (final m in before.history) {'seat': m.seat, 'action': m.action.id},
    ],
    'taken_this_turn': before.takenThisTurn?.toString(),
  },
  'legal': [for (final a in legal) a.id],
  'seed': before.seed,
  'position': {
    'hands': [for (final h in before.hands) _cards(h)],
    'stock': _cards(before.stock),
    'discard_pile': _cards(before.discardPile),
    'seed': before.seed,
    'dealer': before.dealer,
    'turn': before.turn,
    'scores': before.scores,
    'hands_won': before.handsWon,
  },
};

/// Every decision of the Greedy against Careful game with [seed], over at
/// most [maxHands] hands.
Future<List<(GameState, List<Action>)>> _decisions(
  int seed, {
  int maxHands = 2,
}) async {
  final decisions = <(GameState, List<Action>)>[];
  await playGame(
    [GreedyPlayer(), CarefulPlayer()],
    seed,
    maxHands: maxHands,
    onDecision: (before, _, legal, _) => decisions.add((before, legal)),
  );
  return decisions;
}

void main() {
  group('positionOfDecision', () {
    test('rebuilds the state and its legal actions', () async {
      for (final (s, legal) in await _decisions(3)) {
        final (back, backLegal) = positionOfDecision(_record(s, legal));
        expect(positionJson(back, backLegal), positionJson(s, legal));
      }
    });

    test('throws for an evaluation seed', () async {
      final (s, legal) = (await _decisions(9000000)).first;
      expect(
        () => positionOfDecision(_record(s, legal)),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('throws for a record whose legal differs', () async {
      final (s, legal) = (await _decisions(3)).first;
      final record = _record(s, legal)..['legal'] = ['pass'];
      expect(() => positionOfDecision(record), throwsA(isA<FormatException>()));
    });

    test('throws for a missing field', () async {
      final (s, legal) = (await _decisions(3)).first;
      for (final key in ['hand_no', 'phase', 'legal', 'view', 'position']) {
        final record = _record(s, legal)..remove(key);
        expect(
          () => positionOfDecision(record),
          throwsA(isA<FormatException>()),
          reason: key,
        );
      }
      final noHandsWon = _record(s, legal);
      (noHandsWon['position']! as Map).remove('hands_won');
      expect(
        () => positionOfDecision(noHandsWon),
        throwsA(isA<FormatException>()),
      );
      final noTaken = _record(s, legal);
      (noTaken['view']! as Map).remove('taken_this_turn');
      expect(
        () => positionOfDecision(noTaken),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('DecisionPositions', () {
    test('keeps each position with a choice once and counts the rest',
        () async {
      final game = await _decisions(3);
      final choice = game.firstWhere((d) => d.$2.length > 1);
      final forced = game.firstWhere((d) => d.$2.length == 1);
      final record = _record(choice.$1, choice.$2)..['action'] = 'x';
      final positions = DecisionPositions()
        ..addLines('a.jsonl', [
          jsonEncode({'type': 'game', 'seed': 3}),
          jsonEncode(record),
          '  ',
          jsonEncode(_record(forced.$1, forced.$2)),
        ])
        ..addLines('b.jsonl', [jsonEncode(record)]);
      expect(positions.read, 3);
      expect(positions.single, 1);
      expect(positions.duplicates, 1);
      final kept = positions.positions.single;
      expect(kept.line, positionJson(choice.$1, choice.$2));
      expect(positionJson(kept.state, kept.legal), kept.line);
      expect(kept.played, 'x');
    });

    test('names the file and line of a bad record', () async {
      final (s, legal) = (await _decisions(3)).first;
      final (evalState, evalLegal) = (await _decisions(9000000)).first;
      for (final (bad, why) in [
        ('nope', 'Unexpected character'),
        ('[1]', 'not a decision record ('),
        (jsonEncode(_record(s, legal)..remove('phase')), 'missing field "phase"'),
        (jsonEncode(_record(evalState, evalLegal)), 'game seed 9000000'),
      ]) {
        expect(
          () => DecisionPositions().addLines('a.jsonl', ['', bad]),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              startsWith('a.jsonl line 2: $why'),
            ),
          ),
        );
      }
    });

    test('a check sees every decision, also those not kept', () async {
      final forced = (await _decisions(3)).firstWhere((d) => d.$2.length == 1);
      final positions = DecisionPositions(
        check: (record, legal) => throw FormatException('${legal.single}'),
      );
      expect(
        () => positions.add(_record(forced.$1, forced.$2)),
        throwsFormatException,
      );
      positions.add({'type': 'game'});
    });
  });

  group('own_positions.dart', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('own_positions');
    });
    tearDown(() => dir.delete(recursive: true));

    File write(String name, Iterable<Object?> records) =>
        File('${dir.path}/$name')..writeAsStringSync(
          [for (final r in records) '${jsonEncode(r)}\n'].join(),
        );

    test('writes position lines, without duplicates or forced moves, '
        'in input order', () async {
      final a = await _decisions(3);
      final b = await _decisions(4);
      final game = {'type': 'game', 'game_id': 'g', 'seed': 3};
      final first = write('a.jsonl', [
        for (final (s, legal) in a) _record(s, legal),
        game,
        _record(a.last.$1, a.last.$2),
      ]);
      final second = write('b.jsonl', [
        for (final (s, legal) in b) _record(s, legal),
        _record(a.first.$1, a.first.$2),
      ]);
      final out = File('${dir.path}/out.jsonl');
      final r = await run([
        '--in', '${first.path},${second.path}', '--out', out.path, //
      ]);
      expect(r.exitCode, 0, reason: r.stderr);

      final expected = <String>[];
      var single = 0;
      var duplicates = 0;
      for (final (s, legal) in [...a, a.last, ...b, a.first]) {
        if (legal.length < 2) {
          single++;
          continue;
        }
        final line = positionJson(s, legal);
        if (expected.contains(line)) {
          duplicates++;
        } else {
          expected.add(line);
        }
      }
      expect(single, greaterThan(0));
      expect(duplicates, greaterThanOrEqualTo(2));
      expect(await out.readAsLines(), expected);
      final read = a.length + b.length + 2;
      expect(r.stderr, contains('$read records read'));
      expect(r.stderr, contains('${expected.length} positions kept'));
      expect(r.stderr, contains('$duplicates duplicates dropped'));
      expect(
        r.stderr,
        contains('$single positions with one legal action skipped'),
      );
    });

    test('an evaluation seed stops the run with no file', () async {
      final train = await _decisions(3);
      final eval = await _decisions(9000000);
      final input = write('in.jsonl', [
        _record(train.first.$1, train.first.$2),
        _record(eval.first.$1, eval.first.$2),
      ]);
      final out = File('${dir.path}/out.jsonl');
      final r = await run(['--in', input.path, '--out', out.path]);
      expect(r.exitCode, 1);
      expect(r.stderr, contains('line 2'));
      expect(r.stderr, contains('9000000'));
      expect(out.existsSync(), isFalse);
    });

    test('a record whose legal differs stops the run with no file', () async {
      final d = await _decisions(3);
      final wrong = _record(d[1].$1, d[1].$2)..['legal'] = ['pass'];
      final input = write('in.jsonl', [_record(d[0].$1, d[0].$2), wrong]);
      final out = File('${dir.path}/out.jsonl');
      final r = await run(['--in', input.path, '--out', out.path]);
      expect(r.exitCode, 1);
      expect(r.stderr, contains('line 2'));
      expect(out.existsSync(), isFalse);
    });

    test(
      'a record without a needed field stops the run with no file',
      () async {
        final d = await _decisions(3);
        final input = write('in.jsonl', [
          _record(d[0].$1, d[0].$2)..remove('position'),
        ]);
        final out = File('${dir.path}/out.jsonl');
        final r = await run(['--in', input.path, '--out', out.path]);
        expect(r.exitCode, 1);
        expect(r.stderr, contains('line 1'));
        expect(out.existsSync(), isFalse);
      },
    );

    test('--in and --out are needed', () async {
      final r = await run(['--out', '${dir.path}/out.jsonl']);
      expect(r.exitCode, 64);
      expect(r.stderr, contains('usage'));
    });

    test('a repeated --in stops the run with the usage and no file', () async {
      final a = await _decisions(3);
      final b = await _decisions(4);
      final first = write('a.jsonl', [_record(a.first.$1, a.first.$2)]);
      final second = write('b.jsonl', [_record(b.first.$1, b.first.$2)]);
      final out = File('${dir.path}/out.jsonl');
      final r = await run([
        '--in', first.path, '--in', second.path, '--out', out.path, //
      ]);
      expect(r.exitCode, 64);
      expect(r.stderr, contains('usage'));
      expect(r.stderr, contains('comma-separated'));
      expect(out.existsSync(), isFalse);
    });
  });
}
