// The connection to Gin Against the House (bin/house/), with a pretended
// bridge: no test needs his code, cargo, git or the network.
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

import '../bin/src/gin_bot/house_player.dart';
import '../bin/src/gin_bot/match_command.dart';
import '../bin/src/gin_bot/process_player.dart';
import 'look_ahead/net_files.dart';
import 'look_ahead/nets.dart';

// A folder with a space in its name, as a user's may have.
final _temp = Directory.systemTemp.createTempSync('gin_bot house');

typedef _Json = Map<String, Object?>;

void _writeScript(String path, String text) {
  File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync('#!/bin/sh\n$text\n');
  Process.runSync('chmod', ['+x', path]);
}

/// Puts the pretended bridge in [folder] where build.sh leaves the real one.
void _pretendBuilt(Directory folder, Directory log, [String answer = '']) {
  final bridge = File('test/gin_bot/pretended_bridge.dart').absolute.path;
  _writeScript(
    houseProgram(folder.path),
    "exec '${Platform.resolvedExecutable}' '$bridge' '${log.path}' "
    "'$answer' \"\$@\"",
  );
}

/// What the bridges wrote to [log], one list of lines for each.
List<List<String>> _logs(Directory log) => [
  for (final file in log.listSync().whereType<File>()) file.readAsLinesSync(),
];

/// The requests in the lines of one bridge.
List<_Json> _requests(List<String> lines) => [
  for (final line in lines.skip(1))
    if (line != 'ended') jsonDecode(line) as _Json,
];

GameState _play(GameState s, List<Action> actions) => actions.fold(s, apply);

/// The end of a hand in which [knocker] knocked with 7 points of deadwood, or
/// went gin; null: nobody did.
GameState _over(int? knocker, {bool gin = false}) {
  final s = newGame(1);
  final last = gin ? '4♠ 5♠ 6♠ 7♠' : '4♠ 5♠ 6♠ 7♣';
  return GameState.debug(
    seed: 1,
    handNo: 1,
    dealer: 1,
    turn: knocker ?? 0,
    phase: Phase.handOver,
    hands: s.hands,
    stock: s.stock,
    discardPile: s.discardPile,
    scores: const [0, 0],
    handsWon: const [0, 0],
    history: const [],
    takenThisTurn: null,
    lastHand: knocker == null
        ? HandResult.drawn
        : scoreHand(
            knocker: knocker,
            knockerHand: Card.parseAll('A♠ 2♠ 3♠ 5♥ 6♥ 7♥ $last'),
            defenderHand: Card.parseAll('K♠ K♥ Q♦ Q♣ 9♣ 9♦ J♣ 7♦ 2♣ 2♦'),
            kind: gin ? EndKind.gin : EndKind.knock,
          ),
    finalScores: null,
  );
}

void main() {
  setUpAll(() => writeBinaryNet('${_temp.path}/net512-r1.bin', quickNet()));
  tearDownAll(() => _temp.deleteSync(recursive: true));

  late Directory log;
  late Directory folder;
  setUp(() {
    log = _temp.createTempSync('log ');
    folder = _temp.createTempSync('house ');
  });

  test('his cards are numbered spades, hearts, diamonds, clubs', () {
    final all = [for (final card in fullDeck()) Discard(card)];
    var id = 0;
    for (final suit in ['♠', '♥', '♦', '♣']) {
      for (final rank in 'A 2 3 4 5 6 7 8 9 10 J Q K'.split(' ')) {
        final card = Card.parse('$rank$suit');
        expect(houseNumber(card), id);
        final answer = {'t': 'disc', 'c': id, 'knock': false};
        expect(houseAction(answer, all), Discard(card));
        id++;
      }
    }
    expect(id, 52);
  });

  group('the request', () {
    final start = newGame(5);
    final up = start.discardPile.single;
    List<int> sorted(List<Card> hand) => hand.map(houseNumber).toList()..sort();
    _Json view(GameState s) => houseView(viewFor(s, s.turn), legalActions(s));

    test('for the upcard', () {
      expect(view(start), {
        'me': 0,
        'hand': sorted(start.hands[0]),
        'pile': [houseNumber(up)],
        'up': houseNumber(up),
        'stockCount': 31,
        'phase': 'first',
        'taken': -1,
        'dealer': 1,
        'score': [0, 0],
        'knockLimit': 10,
        'targetScore': 100,
        'log': <Object?>[],
      });
    });

    test('after both passed, with only the stock to draw from', () {
      final s = _play(start, const [PassUpcard(), PassUpcard()]);
      expect(view(s), {
        'me': 0,
        'hand': sorted(start.hands[0]),
        'pile': [houseNumber(up)],
        'up': houseNumber(up),
        'stockCount': 31,
        'phase': 'forced',
        'taken': -1,
        'dealer': 1,
        'score': [0, 0],
        'knockLimit': 10,
        'targetScore': 100,
        'log': [
          {'p': 0, 't': 'pass'},
          {'p': 1, 't': 'pass'},
        ],
      });
    });

    test('for a discard after the upcard was taken', () {
      final s = _play(start, [const PassUpcard(), TakeUpcard(up)]);
      expect(view(s), {
        'me': 1,
        'hand': sorted([...start.hands[1], up]),
        'pile': <int>[],
        'up': houseNumber(up),
        'stockCount': 31,
        'phase': 'disc',
        'taken': houseNumber(up),
        'dealer': 1,
        'score': [0, 0],
        'knockLimit': 10,
        'targetScore': 100,
        'log': [
          {'p': 0, 't': 'pass'},
          {'p': 1, 't': 'take', 'c': houseNumber(up)},
        ],
      });
    });

    test('for a draw, in a later hand', () {
      final deal = GameState.debug(
        seed: 5,
        handNo: 2,
        dealer: 0,
        turn: 1,
        phase: Phase.upcard,
        hands: start.hands,
        stock: start.stock,
        discardPile: start.discardPile,
        scores: const [12, 34],
        handsWon: const [1, 1],
        history: const [],
        takenThisTurn: null,
        lastHand: null,
        finalScores: null,
      );
      final [first, second, ...] = deal.hands[1];
      final [third, ...] = deal.hands[0];
      final s = _play(deal, [
        ...[TakeUpcard(up), Discard(first)],
        ...[TakeDiscard(first), Discard(third)],
        ...[const DrawStock(), Discard(second)],
      ]);
      expect(view(s), {
        'me': 0,
        'hand': sorted([...deal.hands[0].skip(1), first]),
        'pile': [houseNumber(third), houseNumber(second)],
        'up': houseNumber(up),
        'stockCount': 30,
        'phase': 'draw',
        'taken': -1,
        'dealer': 0,
        'score': [12, 34],
        'knockLimit': 10,
        'targetScore': 100,
        'log': [
          {'p': 1, 't': 'take', 'c': houseNumber(up)},
          {'p': 1, 't': 'disc', 'c': houseNumber(first), 'knock': false},
          {'p': 0, 't': 'take', 'c': houseNumber(first)},
          {'p': 0, 't': 'disc', 'c': houseNumber(third), 'knock': false},
          {'p': 1, 't': 'stock'},
          {'p': 1, 't': 'disc', 'c': houseNumber(second), 'knock': false},
        ],
      });
    });
  });

  test('his answers are moves, if they are legal', () {
    final card = Card.parse('7♦');
    final other = Card.parse('8♦');
    final id = houseNumber(card);
    final upcard = [TakeUpcard(card), const PassUpcard()];
    final draw = [const DrawStock(), TakeDiscard(card)];
    final discard = [Discard(card), Knock(card), Discard(other), Gin(other)];
    expect(houseAction({'t': 'pass'}, upcard), const PassUpcard());
    expect(houseAction({'t': 'take', 'c': id}, upcard), TakeUpcard(card));
    expect(houseAction({'t': 'take', 'c': id}, draw), TakeDiscard(card));
    expect(houseAction({'t': 'stock'}, draw), const DrawStock());
    for (final (knock, c, move) in [
      (false, card, Discard(card)),
      (true, card, Knock(card)),
      (false, other, Discard(other)),
      (true, other, Gin(other)),
    ]) {
      final answer = {'t': 'disc', 'c': houseNumber(c), 'knock': knock};
      expect(houseAction(answer, discard), move);
    }

    for (final (answer, legal) in <(Object?, List<Action>)>[
      ({'t': 'pass'}, draw),
      ({'t': 'stock'}, upcard),
      ({'t': 'take', 'c': id}, discard),
      ({'t': 'disc', 'c': 0, 'knock': false}, discard),
      ({'t': 'disc', 'c': 52, 'knock': false}, discard),
      ({'t': 'disc', 'c': id, 'knock': true}, [Discard(card)]),
      ({'t': 'disc', 'c': 'x'}, discard),
      ({'t': 'resign'}, draw),
      (<String, Object?>{}, draw),
      ([1], draw),
      (null, draw),
    ]) {
      expect(houseAction(answer, legal), isNull, reason: '$answer');
    }
  });

  group('HousePlayer', () {
    final start = newGame(5);
    final view = viewFor(start, 0);
    final legal = legalActions(start);

    Future<HousePlayer> player({bool grandmaster = false}) =>
        HousePlayer.start(folder.path, grandmaster: grandmaster, seed: 77);

    for (final (grandmaster, strength) in [
      (false, 'tournament'),
      (true, 'grandmaster'),
    ]) {
      test('starts the bridge for $strength', () async {
        _pretendBuilt(folder, log);
        final house = await player(grandmaster: grandmaster);
        expect(house.name, 'house');
        expect((await house.decide(view, legal)).action, const PassUpcard());
        await house.close();
        final lines = _logs(log).single;
        expect(jsonDecode(lines.first), [
          '${folder.path}/source/models',
          strength,
          '77',
        ]);
        expect(lines.last, 'ended');
      });
    }

    test('counts what the hands show about the opponent', () async {
      _pretendBuilt(folder, log);
      final house = await player();
      await house.decide(view, legal);
      for (final over in [
        _over(1),
        _over(1, gin: true),
        _over(null),
        _over(0),
      ]) {
        house.handOver(over);
        await house.decide(view, legal);
      }
      await house.close();
      _Json profile(int hands, int knocks, int deadwood, int gins) => {
        'handsObserved': hands,
        'totalOppKnocks': knocks,
        'sumOppKnockDw': deadwood,
        'totalOppGins': gins,
        'totalOppTakes': 0,
        'totalOppTurns': 0,
      };
      final requests = _requests(_logs(log).single);
      expect(requests.first.keys, ['view', 'profile']);
      expect(requests.map((request) => request['profile']), [
        profile(0, 0, 0, 0),
        // A knock, a gin, a drawn hand, and a knock of its own.
        profile(1, 1, 7, 0),
        profile(2, 2, 7, 1),
        profile(2, 2, 7, 1),
        profile(3, 2, 7, 1),
      ]);
    });

    test('counts what the opponent takes and draws, at once', () async {
      _pretendBuilt(folder, log);
      final house = await player();
      final up = start.discardPile.single;
      final [first, ...] = start.hands[0];
      final [second, third, ...] = start.hands[1];
      // Seat 0, the opponent, takes the upcard and then draws from the stock.
      var s = _play(start, [TakeUpcard(up), Discard(first)]);
      await house.decide(viewFor(s, 1), legalActions(s));
      s = _play(s, [const DrawStock(), Discard(second)]);
      s = _play(s, [const DrawStock(), Discard(up)]);
      await house.decide(viewFor(s, 1), legalActions(s));
      // Its own take does not count; the finished hand does, though drawn.
      s = _play(s, [TakeDiscard(up), Discard(third)]);
      house.handOver(
        GameState.debug(
          seed: 5,
          handNo: 1,
          dealer: 1,
          turn: 0,
          phase: Phase.handOver,
          hands: s.hands,
          stock: s.stock,
          discardPile: s.discardPile,
          scores: const [0, 0],
          handsWon: const [0, 0],
          history: s.history,
          takenThisTurn: null,
          lastHand: HandResult.drawn,
          finalScores: null,
        ),
      );
      await house.decide(viewFor(start, 1), legalActions(start));
      await house.close();
      final profiles = _requests(_logs(log).single)
          .map((request) => request['profile']! as Map);
      expect(profiles.map((p) => [p['totalOppTakes'], p['totalOppTurns']]), [
        [1, 1],
        [1, 2],
        [1, 2],
      ]);
    });

    test('counts a knock before its own first move', () async {
      _pretendBuilt(folder, log);
      final house = await player();
      house.handOver(_over(0));
      final s = apply(start, const PassUpcard());
      await house.decide(viewFor(s, 1), legalActions(s));
      await house.close();
      final profile = _requests(_logs(log).single).single['profile']! as Map;
      expect(profile['totalOppKnocks'], 1);
    });

    for (final (answer, problem) in [
      ('I would knock', 'not JSON'),
      ('[1]', 'not a legal move'),
      ('{"t":"stock"}', 'not a legal move'),
      ('exit', 'It wrote:\nbelief net'),
    ]) {
      test('refuses this answer: $answer', () async {
        _pretendBuilt(folder, log, answer);
        final house = await player();
        await expectLater(
          house.decide(view, legal),
          throwsA(
            isA<BotError>()
                .having((e) => e.problem, 'problem', contains(problem))
                .having((e) => e.question, 'question', startsWith('{"view":'))
                .having(
                  (e) => e.answer,
                  'answer',
                  answer == 'exit' ? null : answer,
                ),
          ),
        );
        await house.close();
      });
    }
  });

  group('match --vs', () {
    Future<({int code, String out, String err})> match(
      String vs, [
      List<String> more = const [],
    ]) async {
      final out = StringBuffer(), err = StringBuffer();
      final code = await matchCommand(
        [
          ...['--level', '1', '--vs', vs, '--games', '2', '--seed', '40'],
          ...['--files', _temp.path, ...more],
        ],
        out,
        err,
        houseFolder: folder.path,
      );
      return (code: code, out: '$out', err: '$err');
    }

    for (final (vs, strength) in [
      ('house', 'tournament'),
      ('house:grandmaster', 'grandmaster'),
    ]) {
      test('$vs plays whole games', () async {
        _pretendBuilt(folder, log);
        final record = '${folder.path}/match.jsonl';
        final (:code, :out, :err) = await match(vs, ['--record', record]);
        expect(code, 0, reason: err);
        expect(jsonDecode(File(record).readAsLinesSync().first), {
          'level': 'level1',
          'opponent': vs,
          'networks': ['net512-r1', 'dd74715'],
          'seed': 40,
        });
        final lines = const LineSplitter().convert(out);
        expect(
          lines.first,
          'level1 (net512-r1, no search) vs house ($strength, dd74715)',
        );
        expect(lines[2], startsWith('level1 won '));
        expect(lines.last, matches(r'^time per move: level1 .*, house .*ms$'));

        final logs = _logs(log);
        expect(logs, hasLength(2));
        final seats = <Object?>{};
        for (final lines in logs) {
          expect(jsonDecode(lines.first), contains(strength));
          expect(lines.last, 'ended');
          final requests = _requests(lines);
          seats.addAll(requests.map((r) => (r['view']! as Map)['me']));
          // The ends of the hands reach the profile.
          final profile = requests.last['profile']! as Map;
          expect(profile['handsObserved'], greaterThan(0));
        }
        expect(seats, {0, 1});
      });
    }

    test('house stops when the bridge does', () async {
      _pretendBuilt(folder, log, 'exit');
      final (:code, :out, :err) = await match('house');
      expect((code, out), (1, ''));
      expect(err, contains('seed 40'));
      expect(err, contains('question: {"view":'));
      expect(err, contains('belief net'));
    });

    test('house before the build makes no record', () async {
      final record = '${log.path}/match.jsonl';
      final (:code, :out, :err) = await match('house', ['--record', record]);
      expect((code, out), (1, ''));
      expect(err, contains("bash '${folder.path}/build.sh'"));
      expect(File(record).existsSync(), isFalse);
    });
  });

  group('build.sh', () {
    /// Runs a copy of the script in [folder], from elsewhere, with only the
    /// programs in [path] and the [settings] in its environment.
    Future<ProcessResult> build(
      String path, [
      Map<String, String> settings = const {},
    ]) {
      for (final name in ['build.sh', 'bridge.rs']) {
        File('bin/house/$name').copySync('${folder.path}/$name');
      }
      return Process.run(
        '/bin/bash',
        ['${folder.path}/build.sh'],
        environment: {'PATH': path, 'LOG': '${log.path}/calls', ...settings},
        workingDirectory: _temp.path,
      );
    }

    /// Pretended git, rustc and cargo, as a path for [build]. Like the real
    /// one, cargo builds into a folder named after the target if it is told
    /// one, by `--target` or else by the user's settings.
    String pretendedPrograms() {
      final programs = _temp.createTempSync('programs ');
      _writeScript('${programs.path}/git', r'''
echo "git $*" >>"$LOG"
case "$*" in
  *clone*) for last; do :; done; mkdir -p "$last/.git" "$last/src" ;;
  *rev-parse*) echo dd74715000000000000000000000000000000000 ;;
esac''');
      _writeScript('${programs.path}/rustc', r'''
echo "rustc 1.90.0"
echo "host: pretended-host"
echo "release: 1.90.0"''');
      _writeScript('${programs.path}/cargo', r'''
echo "cargo $*" >>"$LOG"
cmp src/bin/bridge.rs ../bridge.rs || exit 1
target=${CARGO_BUILD_TARGET:-}
while [ $# -gt 0 ]; do
  if [ "$1" = --target ]; then target=$2; fi
  shift
done
out=target/${target:+$target/}release
mkdir -p "$out" && echo "built${target:+ for $target}" >"$out/bridge"''');
      return '${programs.path}:/usr/bin:/bin';
    }

    test('says what is missing', () async {
      final result = await build(log.path);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('git is missing'));
      expect(result.stderr, contains('cargo is missing'));
      expect(result.stderr, contains('rustc is missing'));
      expect(Directory('${folder.path}/source').existsSync(), isFalse);
    });

    test('fetches his commit once and builds the bridge', () async {
      final path = pretendedPrograms();
      final calls = File('${log.path}/calls');

      final first = await build(path);
      expect(first.exitCode, 0, reason: '${first.stderr}');
      expect(
        File(houseProgram(folder.path)).readAsStringSync(),
        'built for pretended-host\n',
      );
      expect(
        calls.readAsStringSync(),
        allOf(
          contains('https://github.com/QuinnLott/gin-against-the-house'),
          contains(RegExp('git .*checkout.* $houseCommit\n')),
          contains('cargo build --release --bin bridge'),
        ),
      );

      calls.deleteSync();
      final second = await build(path);
      expect(second.exitCode, 0, reason: '${second.stderr}');
      expect(calls.readAsStringSync(), isNot(contains('clone')));
      expect(calls.readAsStringSync(), contains('cargo build'));
    });

    test('builds for this computer whatever target the user has set', () async {
      final result = await build(pretendedPrograms(), {
        'CARGO_BUILD_TARGET': 'other-target',
      });
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(isHouseBuilt(folder.path), isTrue);
      expect(
        File(houseProgram(folder.path)).readAsStringSync(),
        'built for pretended-host\n',
      );
    });
  });
}
