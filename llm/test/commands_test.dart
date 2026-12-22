import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/commands.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:test/test.dart';

import 'support/fake_client.dart';
import 'support/fake_models.dart';

typedef Command = Future<int> Function(
  List<String> args,
  StringSink out,
  StringSink err,
  OpenModel open,
);

const commands = <String, Command>{
  'match': matchCommand,
  'h2h': h2hCommand,
  'own_positions': ownPositionsCommand,
  'value_lost': valueLostCommand,
  'probs': probsCommand,
  'disagreements': disagreementsCommand,
};

/// What a command wrote and its exit code.
typedef CommandResult = ({int exitCode, String stdout, String stderr});

Future<CommandResult> run(
  String command,
  List<String> args,
  FakeModels models,
) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final code = await commands[command]!(args, out, err, models.open);
  return (exitCode: code, stdout: '$out', stderr: '$err');
}

/// The records of the log at [path] with [type], in order.
List<Map<String, Object?>> records(String path, String type) => [
  for (final line in File(path).readAsLinesSync())
    if (jsonDecode(line) case final Map<String, Object?> r
        when r['type'] == type)
      r,
];

/// The game with [seed] played without the tools, [a] in seat [seatOfA].
Future<GameRecord> direct(int seed, int seatOfA, Player a, Player b) =>
    playGame(seatOfA == 0 ? [a, b] : [b, a], seed);

LlmPlayer player(LlmClient client, int seed) => LlmPlayer(
  client: client,
  mode: AnswerMode.score,
  gameSeed: seed,
  withRules: false,
);

String pct(double x) => (x * 100).toStringAsFixed(1);

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('commands'));
  tearDown(() => dir.delete(recursive: true));

  String path(String name) => '${dir.path}/$name';
  FakeModels one(LlmClient client) => FakeModels({'m': client});

  /// Writes two positions with values (0 for the first legal move, 1 for the
  /// next, …) and prompts to positions.jsonl, for value_lost and probs.
  Future<List<Map<String, Object?>>> writePositions() async {
    final lines = <Map<String, Object?>>[];
    for (final (s, legal) in (await trainingCandidates(1)).take(2)) {
      final view = viewFor(s, s.turn);
      final prompt = buildPrompt(
        view,
        legal,
        mode: AnswerMode.score,
        shuffleSeed: shuffleSeedFor(s.seed, view),
      );
      lines.add({
        ...jsonDecode(positionJson(s, legal)) as Map<String, Object?>,
        'values': {for (final (i, a) in legal.indexed) a.id: i},
        'system': prompt.system,
        'user': prompt.user,
        'letters': [for (final a in prompt.order) a.id],
      });
    }
    File(
      path('positions.jsonl'),
    ).writeAsStringSync([for (final l in lines) '${jsonEncode(l)}\n'].join());
    return lines;
  }

  /// Arguments that make each tool run with the model `m` on [device].
  Future<Map<String, List<String>>> goodArgs(String device) async {
    await writePositions();
    final log = await run('match', [
      '--model', 'm', '--vs', 'random', '--mode', 'score', '--games', '1', //
      '--out', path('match.jsonl'),
    ], one(knockingClient('a')));
    expect(log.exitCode, 0, reason: log.stderr);
    return {
      'match': [
        '--model', 'm', '--vs', 'random', '--mode', 'score', '--games', '2', //
        '--out', path('out.jsonl'), '--device', device,
      ],
      'h2h': ['m', 'm', '1', '1', path('out.jsonl')],
      'own_positions': [
        '--model', 'm', '--count', '9', '--seed', '1', //
        '--out', path('out.jsonl'), '--device', device,
      ],
      'value_lost': [
        '--model', 'm', '--positions', path('positions.jsonl'), //
        '--device', device,
      ],
      'probs': [
        '--model', 'm', '--positions', path('positions.jsonl'), //
        '--rules', 'no', '--out', path('out.jsonl'), '--device', device,
      ],
      'disagreements': [
        '--model', 'm', '--in', path('match.jsonl'), //
        '--out', path('out.jsonl'), '--device', device,
      ],
    };
  }

  group('match', () {
    List<String> args(int games, int seed) => [
      '--model', 'm', '--vs', 'random', '--mode', 'score', '--rules', 'no', //
      '--games', '$games', '--seed', '$seed', '--out', path('out.jsonl'),
    ];

    test('alternates seats and sums up the model\'s side', () async {
      // The seeds hold a win and a loss, so a mix-up of the sides would show.
      const games = 6;
      final client = knockingClient('fake');
      final models = one(client);
      final r = await run('match', args(games, 1), models);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(r.stderr, isEmpty);
      expect(models.opened, [(path: 'm', gpu: false)]);
      expect(models.closed, ['m']);

      final lines = r.stdout.trim().split('\n');
      expect(lines, hasLength(games + 8));
      expect(lines.take(2), [
        'loading m on cpu (the first run downloads it)',
        'backend: fake-cpu',
      ]);
      final logged = records(path('out.jsonl'), 'game');
      expect(logged, hasLength(games));
      var wins = 0, points = 0, botPoints = 0;
      for (var g = 0; g < games; g++) {
        final seed = 1 + g;
        final seat = g % 2;
        final game = await direct(
          seed,
          seat,
          player(client, seed),
          botByName('random', seed * 2),
        );
        expect(logged[g]['game_id'], 'fake-random-score-s$seed');
        expect(logged[g]['seed'], seed);
        expect(logged[g]['final_scores'], game.finalScores);
        expect(logged[g]['winner'], game.winner);
        expect(
          logged[g]['player_types'],
          seat == 0 ? ['local_llm', 'bot'] : ['bot', 'local_llm'],
        );
        expect(logged[g]['device'], 'cpu');
        final won = game.winner == seat;
        if (won) wins++;
        points += game.finalScores[seat];
        botPoints += game.finalScores[1 - seat];
        expect(
          lines[2 + g],
          'game ${g + 1}/$games seed $seed: '
          '${won
              ? 'model won'
              : game.winner == null
              ? 'no winner'
              : 'random won'} '
          '${game.finalScores[seat]}–${game.finalScores[1 - seat]}',
        );
      }
      expect(wins, inExclusiveRange(0, games));
      final summary = lines.skip(2 + games).toList();
      final w = wilson(wins, games);
      expect(
        summary[0],
        'fake on cpu (score, prompt ${promptVersionFor(withRules: false)}) '
        'vs random: wins $wins/$games  '
        '${pct(wins / games)}% [${pct(w.lo)}–${pct(w.hi)}]',
      );
      expect(
        summary[1],
        startsWith(
          'points per game: model ${(points / games).round()}, '
          'random ${(botPoints / games).round()}  gin ',
        ),
      );
      expect(summary[2], startsWith('hands: model won '));
      final decisions = records(path('out.jsonl'), 'decision');
      expect(
        summary[3],
        'decisions ${decisions.length}  fallbacks 0  '
        'games with a fallback, never counted as wins: 0',
      );
      expect(summary[4], startsWith('seconds per decision: mean '));
      expect(summary[5], 'log: ${path('out.jsonl')}');
    });

    test('does not count a game won with a fallback', () async {
      final r = await run('match', args(2, 1), one(failingClient('fake')));
      expect(r.exitCode, 0, reason: r.stderr);
      final logged = records(path('out.jsonl'), 'game');
      expect([for (final g in logged) g['winner']], [0, 1]);
      final points = [
        for (final (g, record) in logged.indexed)
          (record['final_scores']! as List)[g] as int,
      ];
      for (var g = 0; g < 2; g++) {
        expect(
          r.stdout,
          contains(
            'game ${g + 1}/2 seed ${g + 1}: '
            'model won with a fallback, not counted ${points[g]}–',
          ),
        );
      }
      expect(r.stdout, contains('vs random: wins 0/2  0.0%'));
      expect(r.stdout, contains('never counted as wins: 2'));
      final average = ((points[0] + points[1]) / 2).round();
      expect(r.stdout, contains('points per game: model $average, '));
    });
  });

  group('h2h', () {
    test('plays every seed in both seats and sums up by side', () async {
      final clients = [
        knockingClient('a'),
        FakeLlmClient.answering(
          (r) => LlmReply(raw: 'A', action: r.choices.first),
          model: 'b',
        ),
      ];
      final models = FakeModels({
        'x/one-Q4.gguf': clients[0],
        'x/two-Q4.gguf': clients[1],
      });
      final r = await run('h2h', [
        'x/one-Q4.gguf', 'x/two-Q4.gguf', '3,5', '2', path('out.jsonl'), //
      ], models);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(models.opened, [
        (path: 'x/one-Q4.gguf', gpu: true),
        (path: 'x/two-Q4.gguf', gpu: true),
      ]);
      expect(
        models.closed,
        unorderedEquals(['x/one-Q4.gguf', 'x/two-Q4.gguf']),
      );

      final expected = ['backend: fake-gpu, fake-gpu'];
      final logged = records(path('out.jsonl'), 'game');
      expect(logged, hasLength(4));
      final wins = [0, 0];
      final points = [0, 0];
      final winners = {3: <int?>[], 5: <int?>[]};
      const schedule = [(0, 3), (0, 5), (1, 3), (1, 5)];
      for (final (i, (round, seed)) in schedule.indexed) {
        final game = await direct(
          seed,
          round,
          player(clients[0], seed),
          player(clients[1], seed),
        );
        final names = round == 0 ? ['one', 'two'] : ['two', 'one'];
        expect(logged[i]['game_id'], '${names[0]}-vs-${names[1]}-s$seed');
        expect(logged[i]['players'], round == 0 ? ['a', 'b'] : ['b', 'a']);
        expect(logged[i]['player_types'], ['local_llm', 'local_llm']);
        expect(logged[i]['final_scores'], game.finalScores);
        points[0] += game.finalScores[round];
        points[1] += game.finalScores[1 - round];
        final seat = game.winner;
        final side = seat == null ? null : (seat == round ? 0 : 1);
        if (side != null) wins[side]++;
        winners[seed]!.add(side);
        expected.add(
          'round ${round + 1} seed $seed: ${names[0]} (seat 0) '
          '${game.finalScores[0]} – ${game.finalScores[1]} '
          '${names[1]} (seat 1)  '
          'winner ${seat == null ? 'none' : names[seat]}',
        );
      }
      expect(wins[0], greaterThan(0));
      int swept(int side) =>
          winners.values.where((w) => w[0] == side && w[1] == side).length;
      final split = winners.values.where((w) => w[0] != w[1]).length;
      expect(r.stdout.trim().split('\n'), [
        ...expected,
        'games won: one ${wins[0]}, two ${wins[1]} of 4',
        'points per game: one ${(points[0] / 4).round()}, '
            'two ${(points[1] / 4).round()}',
        'seeds won both seats: one ${swept(0)}, two ${swept(1)}, split $split',
        'games with a fallback: one 0, two 0',
      ]);
    });

    test('does not count a game won with a fallback', () async {
      // Greedy plays for the first model and wins in both seats.
      final models = FakeModels({
        'one-Q4.gguf': failingClient('a'),
        'two-Q4.gguf': knockingClient('b'),
      });
      final r = await run('h2h', [
        'one-Q4.gguf', 'two-Q4.gguf', '1', '1', path('out.jsonl'), //
      ], models);
      expect(r.exitCode, 0, reason: r.stderr);
      final logged = records(path('out.jsonl'), 'game');
      expect([for (final g in logged) g['winner']], [0, 1]);
      final points = [
        for (final (i, g) in logged.indexed)
          (g['final_scores']! as List)[i] as int,
      ];
      expect(
        'winner one with a fallback, not counted\n'.allMatches(r.stdout),
        hasLength(2),
      );
      expect(r.stdout, contains('games won: one 0, two 0 of 2\n'));
      final average = ((points[0] + points[1]) / 2).round();
      expect(r.stdout, contains('points per game: one $average, '));
      expect(r.stdout, contains('both seats: one 0, two 0, split 0\n'));
      expect(r.stdout, contains('games with a fallback: one 2, two 0\n'));
    });
  });

  group('own_positions', () {
    test('writes positions of the model\'s games', () async {
      final models = one(knockingClient('fake'));
      final args = (await goodArgs('gpu'))['own_positions']!;
      final r = await run('own_positions', args, models);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(r.stdout, isEmpty);
      final lines = r.stderr.trim().split('\n');
      expect(lines.take(2), [
        'loading m on gpu (the first run downloads it)',
        'backend: fake-gpu',
      ]);
      expect(lines[2], startsWith('game 1 seed 1: '));
      expect(r.stderr, contains(' games played, 9 positions, '));
      expect(lines.last, startsWith('model wins: against careful '));
      expect(File(path('out.jsonl')).readAsLinesSync(), hasLength(9));
      expect(models.closed, ['m']);
    });

    test('stops below the evaluation seeds', () async {
      final models = one(knockingClient('fake'));
      final r = await run('own_positions', [
        '--model', 'm', '--count', '50', '--seed', '8999999', //
        '--out', path('out.jsonl'),
      ], models);
      expect(r.exitCode, 1);
      expect(r.stderr, contains('Not 50 positions from games below it, only '));
      expect(File(path('out.jsonl')).readAsLinesSync(), isNotEmpty);
      expect(models.closed, ['m']);
    });
  });

  test('value_lost measures the model against the values', () async {
    final positions = await writePositions();
    final client = FakeLlmClient.answering((r) {
      final line = positions.firstWhere((p) => p['user'] == r.prompt.user);
      return LlmReply(raw: 'A', action: (line['legal']! as List)[0] as String);
    }, model: 'fake');
    final models = one(client);
    final r = await run('value_lost', [
      '--model', 'm', '--positions', path('positions.jsonl'), //
    ], models);
    expect(r.exitCode, 0, reason: r.stderr);
    final lost = [for (final p in positions) (p['legal']! as List).length - 1];
    final mean = ((lost[0] + lost[1]) / 2).toStringAsFixed(2);
    expect(
      r.stdout,
      startsWith(
        'loading m on cpu (the first run downloads it)\n'
        'backend: fake-cpu\n'
        'fake on cpu (score, prompt v2): value lost $mean over 2 positions | ',
      ),
    );
    expect(r.stdout, contains('\ndecisions 2  fallbacks 0\nseconds per '));
    expect(models.closed, ['m']);
  });

  test('probs writes the probabilities in letter order', () async {
    final position = (await writePositions()).first;
    final models = one(knockingClient('fake'));
    final r = await run('probs', [
      '--model', 'm', '--positions', path('positions.jsonl'), //
      '--rules', 'no', '--count', '1', '--out', path('out.jsonl'),
    ], models);
    expect(r.exitCode, 0, reason: r.stderr);
    expect(r.stdout, endsWith('1 positions: ${path('out.jsonl')}\n'));
    final letters = position['letters']! as List;
    final knock = letters.indexWhere(
      (id) => '$id'.contains('gin') || '$id'.startsWith('knock'),
    );
    final best = knock < 0 ? 0 : knock;
    expect(jsonDecode(File(path('out.jsonl')).readAsStringSync()), {
      'seed': position['seed'],
      'letters': letters,
      'probabilities': [
        for (var i = 0; i < letters.length; i++) i == best ? 0.75 : 0.25,
      ],
    });
    expect(models.closed, ['m']);
  });

  test('disagreements writes the positions where the models differ', () async {
    // The logged games have the rules in the prompt, as this tool does.
    final args = (await goodArgs('cpu'))['disagreements']!;
    final same = await run('disagreements', args, one(knockingClient('b')));
    expect(same.exitCode, 0, reason: same.stderr);
    expect(same.stdout, contains('\ndisagreements 0 | draw 0 | '));
    expect(File(path('out.jsonl')).readAsLinesSync(), isEmpty);

    final last = FakeLlmClient.answering(
      (r) => LlmReply(raw: 'Z', action: r.choices.last),
      model: 'b',
    );
    final models = one(last);
    final other = await run('disagreements', args, models);
    expect(other.exitCode, 0, reason: other.stderr);
    final kept = File(path('out.jsonl')).readAsLinesSync();
    expect(kept, isNotEmpty);
    expect(other.stdout, contains('\ndisagreements ${kept.length} | '));
    expect(models.closed, ['m']);
  });

  group('without opening a model', () {
    Future<void> stops(
      String command,
      List<String> args,
      int exitCode,
      Object stderr,
    ) async {
      final models = one(knockingClient('fake'));
      final r = await run(command, args, models);
      expect(r.exitCode, exitCode, reason: '$command $args');
      expect(r.stderr, stderr, reason: '$command $args');
      expect(r.stdout, isEmpty, reason: '$command $args');
      expect(models.opened, isEmpty, reason: '$command $args');
    }

    test('wrong arguments give the usage and exit code 64', () async {
      final good = await goodArgs('cpu');
      for (final command in commands.keys) {
        final usage = contains('usage: dart run bin/$command.dart');
        await stops(command, [], 64, usage);
        await stops(command, ['--nope', '1'], 64, usage);
        if (command == 'h2h') continue;
        final args = good[command]!;
        // The last value is the device.
        await stops(command, [...args.take(args.length - 1), 'tpu'], 64, usage);
        await stops(command, args.skip(2).toList(), 64, usage);
      }
      for (final args in [
        ['a', 'b', 'x', '1', 'o'],
        ['a', 'b', '1', '0', 'o'],
        ['a', 'b', '1,2', '3', 'o'],
      ]) {
        await stops('h2h', args, 64, contains('usage: '));
      }
      await stops(
        'match',
        ['--model', 'm', '--vs', 'gredy'],
        64,
        allOf(startsWith('--vs "gredy": '), contains('usage: ')),
      );
    });

    test('an option given twice stops with exit code 64', () async {
      for (final MapEntry(key: command, value: args) in (await goodArgs(
        'cpu',
      )).entries) {
        if (command == 'h2h') continue; // It has no options.
        await stops(
          command,
          [...args, '--model', 'm'],
          64,
          startsWith('--model given more than once\nusage: '),
        );
      }
    });

    test('a wrong input file stops the tool', () async {
      final bad = path('bad.jsonl');
      File(bad).writeAsStringSync('{"type":"decision"}\n');
      final missing = path('missing.jsonl');
      final out = path('out.jsonl');
      for (final (file, message) in [
        (missing, 'no file $missing\n'),
        (bad, startsWith('$bad line 1: ')),
      ]) {
        await stops(
          'value_lost',
          [
            '--model', 'm', '--positions', file, //
          ],
          64,
          message,
        );
        await stops(
          'probs',
          [
            '--model',
            'm',
            '--positions',
            file,
            '--rules',
            'no',
            '--out',
            out, //
          ],
          64,
          message,
        );
        await stops(
          'disagreements',
          ['--model', 'm', '--in', file, '--out', out],
          file == missing ? 64 : 1,
          message,
        );
      }
      expect(File(out).existsSync(), isFalse);
    });

    test('own_positions refuses an evaluation seed', () async {
      await stops(
        'own_positions',
        [
          '--model', 'm', '--count', '1', '--seed', '9000000', //
          '--out', path('out.jsonl'),
        ],
        1,
        endsWith('. No file written.\n'),
      );
    });
  });

  group('a missing GPU', () {
    test('gives its message and exit code 1 in every tool', () async {
      for (final MapEntry(key: command, value: args) in (await goodArgs(
        'gpu',
      )).entries) {
        final models = FakeModels({'m': const MissingGpuException('no GPU')});
        final r = await run(command, args, models);
        expect(r.exitCode, 1, reason: command);
        expect(r.stderr, endsWith('no GPU\n'), reason: command);
        expect(File(path('out.jsonl')).existsSync(), isFalse, reason: command);
      }
    });

    test('closes the h2h model that is already open', () async {
      final models = FakeModels({
        'a': knockingClient('a'),
        'b': const MissingGpuException('no GPU'),
      });
      final r = await run('h2h', ['a', 'b', '1', '1', path('o')], models);
      expect(r.exitCode, 1);
      expect(models.closed, ['a']);
    });
  });

  group('after an error in the middle of a run', () {
    /// Runs [command] with a sink for both outputs that throws at [line].
    Future<FakeModels> stopAt(String command, String line) async {
      final models = one(knockingClient('fake'));
      final args = (await goodArgs('cpu'))[command]!;
      final sink = ThrowingSink(line);
      await expectLater(
        commands[command]!(args, sink, sink, models.open),
        throwsStateError,
      );
      return models;
    }

    test('match closes the model and has logged every game', () async {
      final models = await stopAt('match', 'game 2/');
      expect(models.closed, ['m']);
      expect(records(path('out.jsonl'), 'game'), hasLength(2));
    });

    test('h2h closes both models and has logged every game', () async {
      final models = await stopAt('h2h', 'round 2 ');
      expect(models.closed, ['m', 'm']);
      expect(records(path('out.jsonl'), 'game'), hasLength(2));
    });

    test('own_positions closes the model and keeps its positions', () async {
      final models = await stopAt('own_positions', 'game 1 ');
      expect(models.closed, ['m']);
      expect(File(path('out.jsonl')).readAsLinesSync(), isNotEmpty);
    });

    test('probs closes the model and keeps the lines so far', () async {
      final args = (await goodArgs('cpu'))['probs']!;
      final reply = LlmReply(raw: 'A', probabilities: const {});
      final models = one(FakeLlmClient([reply, Exception('broken')]));
      await expectLater(run('probs', args, models), throwsException);
      expect(models.closed, ['m']);
      expect(File(path('out.jsonl')).readAsLinesSync(), hasLength(1));
    });

    test('value_lost and disagreements close the model', () async {
      expect((await stopAt('value_lost', 'decisions ')).closed, ['m']);
      expect((await stopAt('disagreements', 'fallbacks ')).closed, ['m']);
    });
  });
}
