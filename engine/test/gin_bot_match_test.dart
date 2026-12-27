// The commands of bin/gin_bot.dart, with level 1 on a small network and with
// bots in other processes. Level 1 needs no native library, so no rustc.
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

import '../bin/gin_bot.dart';
import '../bin/src/gin_bot/match_command.dart';
import '../bin/src/gin_bot/messages.dart';
import '../bin/src/gin_bot/process_player.dart';
import 'look_ahead/net_files.dart';
import 'look_ahead/nets.dart';

// A folder with a space in its name, as a user's may have.
final _temp = Directory.systemTemp.createTempSync('gin_bot match');

typedef _Result = ({int code, String out, String err});

/// Runs gin-bot with [args]; [input] are the lines on its standard input.
Future<_Result> _run(List<String> args, [List<String> input = const []]) async {
  final out = StringBuffer(), err = StringBuffer();
  final lines = Stream.fromIterable([
    for (final line in input) utf8.encode('$line\n'),
  ]);
  final code = await ginBotCommand(args, lines, out, err);
  return (code: code, out: '$out', err: '$err');
}

Future<_Result> _match(String opponent, [List<String> more = const []]) =>
    _run([
      ...['match', '--level', '1', '--vs', opponent, '--files', _temp.path],
      ...more,
    ]);

/// The command of the scripted bot. The shell waits for it, so that the bot is
/// not the process that gin-bot started.
String _bot(String mode, [Directory? log, int moves = 0]) {
  final logged = log == null ? '' : " '${log.path}' $moves";
  return "'${Platform.resolvedExecutable}' test/gin_bot/scripted_bot.dart "
      '$mode$logged; true';
}

/// The process ids of the bots that wrote to [log] and still run.
///
/// One that was killed may need a moment to be gone.
Future<List<String>> _running(Directory log) async {
  final pids = [for (final f in log.listSync()) f.uri.pathSegments.last];
  for (var tries = 0; tries < 40 && pids.any(_runs); tries++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  return pids.where(_runs).toList();
}

/// Completes when a bot that writes to [log] has started.
Future<void> _started(Directory log) async {
  while (log.listSync().isEmpty) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

bool _runs(String pid) {
  try {
    // "pid (name) state …"; Z has ended, only nobody has asked for its result.
    final stat = File('/proc/$pid/stat').readAsStringSync();
    return stat.substring(stat.lastIndexOf(')') + 2)[0] != 'Z';
  } on FileSystemException {
    return false;
  }
}

/// [summary] without the line of times, which are never the same twice.
String _withoutTimes(String summary) => [
  for (final line in const LineSplitter().convert(summary))
    if (!line.startsWith('time per move: ')) line,
].join('\n');

/// Why the example bot can't be tried; null if it can.
String? _python() {
  try {
    if (Process.runSync('python3', ['--version']).exitCode == 0) return null;
  } on ProcessException {
    // Told below.
  }
  return 'python3 is missing: example_bot.py NOT tested';
}

void main() {
  setUpAll(() => writeBinaryNet('${_temp.path}/net512-r1.bin', quickNet()));
  tearDownAll(() => _temp.deleteSync(recursive: true));

  late Directory log;
  setUp(() => log = _temp.createTempSync('log '));

  group('ProcessPlayer', () {
    final start = newGame(5);
    final view = viewFor(start, 0);
    final legal = legalActions(start);

    test('asks its program and plays the answer', () async {
      final bot = await ProcessPlayer.start(_bot('first', log), name: 'Bob');
      expect(bot.name, 'Bob');
      expect((await bot.decide(view, legal)).action, legal.first);
      await bot.close();
      expect(await _running(log), isEmpty);
      expect(log.listSync().whereType<File>().single.readAsLinesSync(), [
        jsonEncode(moveMessage(view, legal)),
      ]);
    });

    test('is named by its command', () async {
      final bot = await ProcessPlayer.start('cat');
      expect(bot.name, 'cat');
      await bot.close();
    });

    test('refuses an answer to a question it has not asked', () async {
      final bot = await ProcessPlayer.start(_bot('twice', log));
      await bot.decide(view, legal);
      await expectLater(
        bot.decide(view, legal),
        throwsA(
          isA<BotError>().having(
            (e) => e.answer,
            'answer',
            '{"move":"${legal.first.id}"}',
          ),
        ),
      );
      await bot.close();
    });

    test('close ends a program that does not end by itself', () async {
      final bot = await ProcessPlayer.start(
        _bot('silent', log),
        limit: const Duration(seconds: 1),
      );
      await _started(log);
      await expectLater(bot.decide(view, legal), throwsA(isA<BotError>()));
      expect(await _running(log), hasLength(1));
      await bot.close();
      expect(await _running(log), isEmpty);
    });
  });

  group('match', () {
    test('plays each deal twice, seats swapped, and sums up', () async {
      final bot = _bot('first', log);
      final (:code, :out, :err) = await _match(bot, [
        ...['--games', '4', '--seed', '40', '--jobs', '2'],
      ]);
      expect(code, 0, reason: err);
      final lines = const LineSplitter().convert(out);
      expect(lines, hasLength(4));
      expect(lines[0], 'level1 (net512-r1, no search) vs $bot');
      expect(
        lines[1],
        '4 games: 2 deals, each played twice with seats swapped',
      );
      expect(
        lines[2],
        matches(r'^level1 won \d of 4: \d+\.\d% \[\d+\.\d–\d+\.\d\]$'),
      );
      expect(lines[3], startsWith('time per move: level1 '));
      expect(lines[3], contains(' ms, $bot '));

      final progress = const LineSplitter().convert(err);
      expect(progress, hasLength(4));
      for (final (i, line) in progress.indexed) {
        expect(line, startsWith('game ${i + 1} of 4 · '));
        expect(line, matches(r' · level1 \d–\d .* · \d+ s so far · about '));
      }

      // One process per game, all ended.
      expect(await _running(log), isEmpty);
      final games = [
        for (final file in log.listSync().whereType<File>())
          [
            for (final line in file.readAsLinesSync())
              jsonDecode(line) as Map<String, Object?>,
          ],
      ];
      expect(games, hasLength(4));
      final seats = <int>[];
      final firstHands = <String>{};
      for (final messages in games) {
        final moves = messages.where((m) => m['type'] == 'move').toList();
        seats.add({for (final m in moves) m['seat']! as int}.single);
        if (moves.first['phase'] == 'upcard') {
          firstHands.add((moves.first['hand']! as List).join(' '));
        }
        expect(messages.last['type'], 'handOver');
        final scores = (messages.last['scores']! as List).cast<int>();
        expect(scores.any((score) => score >= 100), isTrue);
        expect(jsonEncode(messages), isNot(contains('seed')));
        expect(jsonEncode(messages), isNot(contains('big gin')));
      }
      expect(seats..sort(), [0, 0, 1, 1]);
      // It starts in seat 0, once with each deal.
      for (final seed in [40, 41]) {
        expect(firstHands, contains(newGame(seed).hands[0].join(' ')));
      }
    });

    for (final (mode, answer) in [
      ('illegal', 'answer: {"move":"discard everything"}'),
      ('garbage', 'answer: I would knock'),
      ('exit', 'out of ideas'),
    ]) {
      test('stops when the bot does this: $mode', () async {
        final (:code, :out, :err) = await _match(_bot(mode, log, 3), [
          ...['--games', '8', '--seed', '40', '--jobs', '3'],
        ]);
        expect(code, 1);
        expect(out, isEmpty);
        expect(err, matches(RegExp(r'seed 4[0-3]\b')));
        expect(err, contains('question: {"type":"move","handNo":'));
        expect(err, contains(answer));
        expect(await _running(log), isEmpty);
      });
    }

    test('stops when the bot says nothing', () async {
      final out = StringBuffer(), err = StringBuffer();
      final code = await matchCommand(
        [
          ...['--level', '1', '--vs', _bot('silent', log), '--games', '2'],
          ...['--jobs', '1', '--files', _temp.path],
        ],
        out,
        err,
        limit: const Duration(seconds: 3),
      );
      expect(code, 1);
      expect('$out', isEmpty);
      expect('$err', contains('seed 1'));
      expect('$err', contains('question: {"type":"move","handNo":1,'));
      expect('$err', contains('no answer within 3 s'));
      expect(await _running(log), isEmpty);
    });

    test('ends the bots when the program is stopped', () async {
      final program = await Process.start(Platform.resolvedExecutable, [
        ...['bin/gin_bot.dart', 'match', '--level', '1', '--games', '2'],
        ...['--vs', _bot('silent', log), '--files', _temp.path],
      ]);
      unawaited(program.stdout.drain<void>());
      unawaited(program.stderr.drain<void>());
      await _started(log);
      program.kill();
      expect(await program.exitCode, 128 + 15);
      expect(await _running(log), isEmpty);
    });

    test('says what is wrong with a command that is not there', () async {
      final (:code, out: _, :err) = await _match('no-such-bot', [
        ...['--games', '2'],
      ]);
      expect(code, 1);
      expect(err, contains('no-such-bot: not found'));
    });

    test('plays levels against each other, the same in any order', () async {
      final one = await _match('level1', ['--games', '6', '--jobs', '1']);
      expect(one.code, 0, reason: one.err);
      expect(
        one.out,
        startsWith(
          'level1 (net512-r1, no search) vs level1 (net512-r1, no search)\n'
          '6 games: 3 deals, ',
        ),
      );
      // Both play alike, so each wins every deal once.
      expect(one.out, contains('level1 won 3 of 6: 50.0% ['));
      final three = await _match('level1', ['--games', '6', '--jobs', '3']);
      expect(_withoutTimes(three.out), _withoutTimes(one.out));
    });

    test('says how to build the House', () async {
      final empty = _temp.createTempSync('house ');
      for (final house in ['house', 'house:grandmaster']) {
        final out = StringBuffer(), err = StringBuffer();
        final code = await matchCommand(
          ['--level', '1', '--vs', house, '--files', _temp.path],
          out,
          err,
          houseFolder: empty.path,
        );
        expect(code, 1);
        expect('$out', isEmpty);
        expect('$err', contains('--vs $house'));
        expect('$err', contains("bash '${empty.path}/build.sh'"));
      }
    });

    test('names a network that is missing', () async {
      final empty = _temp.createTempSync('empty ');
      final (:code, out: _, :err) = await _run([
        ...['match', '--vs', 'level1', '--files', empty.path],
      ]);
      expect(code, 1);
      expect(err, contains('${empty.path}/net1024-r4.bin'));
    });

    test('lets the example bot play to the end', () async {
      final (:code, :out, :err) = await _match('python3 bin/example_bot.py', [
        ...['--games', '2'],
      ]);
      expect(code, 0, reason: err);
      expect(out, contains(' of 2: '));
    }, skip: _python());
  });

  group('--record', () {
    late String path;
    setUp(() => path = '${log.path}/match.jsonl');

    List<String> args(int games, {int seed = 7}) => [
      ...['--games', '$games', '--seed', '$seed', '--jobs', '2'],
      ...['--record', path],
    ];

    test('goes on after a stop, with the same summary', () async {
      final whole = await _match('level1', args(8));
      expect(whole.code, 0, reason: whole.err);
      final lines = File(path).readAsLinesSync();
      expect(lines, hasLength(9));

      // Stopped in the middle of writing the fifth game.
      final half = lines[5].substring(0, lines[5].length ~/ 2);
      File(path).writeAsStringSync('${lines.take(5).join('\n')}\n$half');
      final rest = await _match('level1', args(8));
      expect(rest.code, 0, reason: rest.err);
      expect(_withoutTimes(rest.out), _withoutTimes(whole.out));
      expect('so far'.allMatches(rest.err), hasLength(4));
      final again = File(path).readAsLinesSync();
      expect(again.take(5), lines.take(5));
      expect(again, hasLength(9));
      expect(
        {for (final line in again.skip(1)) (jsonDecode(line) as Map)['game']},
        {0, 1, 2, 3, 4, 5, 6, 7},
      );
    });

    test('goes on against another program too', () async {
      final bot = _bot('first');
      final whole = await _match(bot, args(4));
      expect(whole.code, 0, reason: whole.err);
      final lines = File(path).readAsLinesSync();
      File(path).writeAsStringSync('${lines.take(3).join('\n')}\n');
      final rest = await _match(bot, args(4));
      expect(_withoutTimes(rest.out), _withoutTimes(whole.out));
    });

    test('takes more games than before, or fewer', () async {
      await _match('level1', args(4));
      final more = await _match('level1', args(6));
      expect(more.out, contains('\n6 games: 3 deals'));
      expect('so far'.allMatches(more.err), hasLength(2));
      final fewer = await _match('level1', args(2));
      expect(fewer.out, contains('\n2 games: 1 deal,'));
      expect(fewer.err, isNot(contains('so far')));
    });

    test('of another match is an error and stays as it is', () async {
      await _match('level1', args(2));
      final before = File(path).readAsStringSync();
      for (final other in [
        await _match('level1', args(2, seed: 8)),
        await _match('level2', args(2)),
        await _match('cat', args(2)),
        await _run([
          ...['match', '--level', '2', '--vs', 'level1', ...args(2)],
          ...['--files', _temp.path],
        ]),
      ]) {
        expect(other.code, 64);
        expect(other.err, contains(path));
        expect(other.out, isEmpty);
      }
      expect(File(path).readAsStringSync(), before);
    });

    test('of something else is an error and stays as it is', () async {
      for (final text in ['my notes', 'my notes\nmore\n']) {
        File(path).writeAsStringSync(text);
        expect((await _match('level1', args(2))).code, 64);
        expect(File(path).readAsStringSync(), text);
      }
    });

    test('cut off in its first line starts anew', () async {
      await _match('level1', args(2));
      final whole = File(path).readAsStringSync();
      File(path).writeAsStringSync(whole.substring(0, 12));
      expect((await _match('level1', args(2))).code, 0);
      expect(File(path).readAsLinesSync(), hasLength(3));
    });

    test('gives the summary of the finished games', () async {
      String game(int n, String? winner) => jsonEncode({
        'game': n,
        'winner': winner,
        'moves': [100, 200],
        'micros': [81200000, 200],
      });
      final header = jsonEncode({
        'level': 'level3',
        'opponent': 'level1',
        'networks': ['net1024-r4', 'net512-r1'],
        'seed': 7,
      });
      // Deals of 1, 0.5, 0.5 and 0 for level 3.
      final winners = [
        ...['level', 'level', 'level', 'opponent'],
        ...['opponent', 'level', 'opponent', 'opponent'],
      ];
      final games = [for (final (n, side) in winners.indexed) game(n, side)];
      File(path).writeAsStringSync('${[header, ...games].join('\n')}\n');
      final match = ['match', '--vs', 'level1', '--files', _temp.path];
      final done = await _run([...match, ...args(8)]);
      expect(
        done.out,
        'level3 (net1024-r4, 120–1,920 deals) vs '
        'level1 (net512-r1, no search)\n'
        '8 games: 4 deals, each played twice with seats swapped\n'
        'level3 won 4 of 8: 50.0% [10.0–90.0]\n'
        'time per move: level3 812 ms, level1 <1 ms\n',
      );

      games.addAll([game(8, null), game(9, null)]);
      File(path).writeAsStringSync('${[header, ...games].join('\n')}\n');
      final drawn = await _run([...match, ...args(10)]);
      expect(drawn.out, contains('level3 won 4 of 10: 50.0% ['));
      expect(
        drawn.out,
        contains('2 games without a winner after 200 hands count half'),
      );
    });
  });

  group('usage and exit code 64 for', () {
    for (final args in [
      <String>[],
      ['fight'],
      ['match'],
      ['match', '--vs', ''],
      ['match', '--vs', 'level4'],
      ['match', '--vs', 'house:mouse'],
      ['match', '--vs', 'level1', '--games', '3'],
      ['match', '--vs', 'level1', '--games', '0'],
      ['match', '--vs', 'level1', '--jobs', '0'],
      ['match', '--vs', 'level1', '--level', '4'],
      ['match', '--vs', 'level1', '--seed', 'x'],
      ['match', '--vs', 'level1', '--speed', '3'],
      ['play', '--level', '0'],
      ['play', '--vs', 'level1'],
    ]) {
      test('"${args.join(' ')}"', () async {
        final (:code, :out, :err) = await _run(args);
        expect(code, 64);
        expect(out, isEmpty);
        expect(err, contains('usage: gin-bot match --vs OPPONENT'));
      });
    }
  });

  group('play', () {
    Future<_Result> play(List<String> input) =>
        _run(['play', '--level', '1', '--files', _temp.path], input);

    test('gives a legal move for each position of a game', () async {
      final input = <String>[];
      final legalMoves = <List<Action>>[];
      await playGame(
        [GreedyPlayer(), GreedyPlayer()],
        3,
        onDecision: (before, seat, legal, _) {
          if (seat != 0) return;
          input.add(jsonEncode(moveMessage(viewFor(before, 0), legal)));
          legalMoves.add(legal);
        },
        onHandOver: (over) => input.add(jsonEncode(handOverMessage(over))),
      );
      final (:code, :out, :err) = await play(input);
      expect((code, err), (0, ''));
      final answers = const LineSplitter().convert(out);
      expect(answers, hasLength(legalMoves.length));
      for (final (i, answer) in answers.indexed) {
        final {'move': id as String} = jsonDecode(answer) as Map;
        expect(legalMoves[i].map((a) => a.id), contains(id));
        expect(id, isNot('big gin'));
      }
    });

    test('answers a line it cannot read with an error and goes on', () async {
      final s = newGame(1);
      final good = moveMessage(viewFor(s, 0), legalActions(s));
      final broken = [
        ...['nonsense', '[1]', '{"type":"dance"}', '{}'],
        jsonEncode({...good, 'phase': 'lunch'}),
        jsonEncode({
          ...good,
          'legal': ['big gin'],
        }),
      ];
      final (:code, :out, err: _) = await play([...broken, jsonEncode(good)]);
      expect(code, 0);
      final answers = [
        for (final line in const LineSplitter().convert(out))
          jsonDecode(line) as Map<String, Object?>,
      ];
      expect(answers, hasLength(broken.length + 1));
      for (final answer in answers.take(broken.length)) {
        expect(answer.keys, ['error']);
      }
      expect(answers.last.keys, ['move']);
    });

    test('names a network that is missing', () async {
      final empty = _temp.createTempSync('empty ');
      final (:code, :out, :err) = await _run([
        ...['play', '--files', empty.path],
      ]);
      expect((code, out), (1, ''));
      expect(err, contains('${empty.path}/net1024-r4.bin'));
    });
  });
}
