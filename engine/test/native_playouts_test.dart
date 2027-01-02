// The playouts in native code (bin/native/) and the recorder that uses them.
// Needs rustc, and g++ for the parts with a pretended graphics card or network.
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/rollout.dart';
import 'package:gin_engine/src/rollout_moves.dart';
import 'package:test/test.dart';

import '../bin/src/batcher.dart';
import '../bin/src/fast_net.dart';
import '../bin/src/playouts.dart';
import '../bin/src/playout_check_command.dart';
import '../bin/src/record_worksheets_command.dart';
import '../bin/src/search_games_command.dart';
import 'look_ahead/net_files.dart';
import 'look_ahead/nets.dart';

final _temp = Directory.systemTemp.createTempSync('native_playouts');
final _library = '${_temp.path}/libfastnet.so';
final _card = '${_temp.path}/libcardnet.so';

bool _has(String program) {
  try {
    return Process.runSync(program, ['--version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

void _build(String program, List<String> args) {
  final done = Process.runSync(program, args);
  if (done.exitCode != 0) fail('$program: ${done.stderr}');
}

/// The first positions of games, so many that every phase comes up often.
final _positions = playoutPositions(firstSeed: 1, deals: 2).take(60).toList();

List<int> _play(PlayOut playOut, PlayoutPosition p) =>
    playOut(p.state, p.hands, p.stocks, p.moves);

/// The records of the files that start with [prefix], in an order that does
/// not depend on which isolate played which game.
List<String> _records(String prefix) {
  const size = 4 * (netInputs + netOutputs + 2);
  final all = <String>[];
  for (final file in Directory(File(prefix).parent.path).listSync()) {
    if (file is! File || !file.path.startsWith('$prefix-')) continue;
    final bytes = file.readAsBytesSync();
    expect(bytes.length % size, 0);
    for (var at = 0; at < bytes.length; at += size) {
      all.add(
        Float32List.sublistView(
          Uint8List.fromList(bytes.sublist(at, at + size)),
        ).join(' '),
      );
    }
  }
  return all..sort();
}

void main() {
  final hasRust = _has('rustc');
  final hasCpp = _has('g++');
  final noRust = hasRust ? null : 'rustc is missing: native code NOT tested';
  final noCard = noRust ?? (hasCpp ? null : 'g++ is missing: card NOT tested');
  if (noCard != null) print(noCard);

  late final String net, guesser;
  setUpAll(() {
    if (hasRust) {
      _build('rustc', [
        ...['--edition', '2021', '-O', '-C', 'target-cpu=native'],
        ...['-C', 'panic=abort', '--crate-type', 'cdylib'],
        ...['bin/native/playout.rs', '-o', _library],
      ]);
    }
    if (hasCpp) {
      _build('g++', [
        ...['-std=c++17', '-O3', '-shared', '-fPIC'],
        ...['test/native/fake_card.cpp', '-o', _card],
      ]);
    }
    net = writeBinaryNet('${_temp.path}/net.gnn', quickNet());
    guesser = writeBinaryNet(
      '${_temp.path}/guesser.gnn',
      twoLayers(dealInputs, dealOutputs, 4),
    );
  });
  tearDownAll(() => _temp.deleteSync(recursive: true));

  // The games from this seed on are short with the network above.
  Future<(int, String, String)> record(
    String out, {
    String? device,
    int jobs = 3,
    int games = 2,
  }) async {
    final text = StringBuffer(), errors = StringBuffer();
    final code = await searchGamesCommand(
      [net, guesser, '$games', '16000060', '$jobs', '${_temp.path}/$out'],
      text,
      errors,
      {'FASTNET': _library, 'CARDNET': _card, 'NET_DEVICE': ?device},
    );
    return (code, '$text', '$errors');
  }

  test('the positions are from all three phases', () {
    for (final phase in [Phase.upcard, Phase.draw, Phase.discard]) {
      expect(
        _positions.where((p) => p.seen.view.phase == phase).length,
        greaterThan(1),
        reason: phase.name,
      );
    }
  });

  test("native code gets each input's weights together", () {
    final library = '${_temp.path}/libfakenet.so';
    _build('g++', [
      ...['-std=c++17', '-shared', '-fPIC'],
      ...['test/native/fake_net.cpp', '-o', library],
    ]);
    final native = FastNet(
      NativeLibrary(library),
      NetWeights([
        // Two inputs to three outputs, then three to one.
        (
          w: Float64List.fromList([1, 2, 3, 4, 5, 6]),
          b: Float64List.fromList([7, 8, 9]),
        ),
        (w: Float64List.fromList([10, 11, 12]), b: Float64List.fromList([13])),
      ]),
      inputs: 2,
      outputs: 1,
    );
    expect(
      [
        for (final (:ins, :outs, :columns, :biases) in native.layers)
          (
            ins,
            outs,
            columns.asTypedList(ins * outs).join(' '),
            biases.asTypedList(outs).join(' '),
          ),
      ],
      [
        (2, 3, '1.0 3.0 5.0 2.0 4.0 6.0', '7.0 8.0 9.0'),
        (3, 1, '10.0 11.0 12.0', '13.0'),
      ],
    );
  }, skip: hasCpp ? null : 'g++ is missing: native layers NOT tested');

  group('play_out', () {
    test('plays as the Dart engine', () {
      final weights = NetWeights.load('test/net/tiny.json');
      final native = FastNet(NativeLibrary(_library), weights);
      final choose = netMoves(weights);
      var compared = 0, longDraws = 0;
      for (final p in _positions) {
        final got = _play(native.playOut, p);
        final seat = p.seen.view.seat, stockCount = p.seen.view.stockCount;
        for (var d = 0; d < p.hands.length; d++) {
          for (var k = 0; k < p.moves.length; k++) {
            final hand = FastHand.of(
              p.seen,
              p.legal,
              opponent: p.hands[d],
              stock: p.stocks.sublist(d * stockCount, (d + 1) * stockCount),
              forNetwork: true,
            );
            var trace = 0;
            for (var m = p.moves[k]; ; m = choose(hand)) {
              // The native code counts big gin as gin; both end the hand.
              final big = m == NetOutput.bigGin.start;
              if (!big) trace = (trace * 163 + m + 1) % 1000000007;
              hand.play(m);
              if (hand.points != null) {
                if (big) trace = -1;
                break;
              }
            }
            // The engine calls a hand a draw after 20 turns without a stock
            // draw, a rule the native code does not have.
            if (hand.points == 0 && hand.stockCount > stockLeftAtDraw) {
              longDraws++;
              continue;
            }
            final at = 2 * (d * p.moves.length + k);
            if (trace == -1) continue;
            final points = seat == 0 ? hand.points! : -hand.points!;
            expect((got[at], got[at + 1]), (points, trace));
            compared++;
          }
        }
      }
      expect(compared, greaterThan(20 * longDraws));
      expect(compared, greaterThan(300));
    });
  }, skip: noRust);

  group('play_out_batched with the Rust network', () {
    test('gives exactly the points and traces of play_out', () {
      final library = NativeLibrary(_library);
      for (final (weights, positions) in [
        (quickNet(), _positions),
        (NetWeights.load('test/net/tiny.json'), _positions),
        // Reaches the limit of 300 moves.
        (neverEnds, _positions.take(4)),
      ]) {
        final native = FastNet(library, weights);
        final batcher = Batcher.rust(native);
        for (final p in positions) {
          expect(_play(batcher.playOut, p), _play(native.playOut, p));
        }
        final counts = batcher.counts;
        expect(counts.rows, greaterThan(counts.batches));
        expect(counts.busy, greaterThan(Duration.zero));
      }
    });

    test('and so with several calls at the same time', () async {
      final native = FastNet(NativeLibrary(_library), quickNet());
      final address = Batcher.rust(native).address;
      final expected = [for (final p in _positions) _play(native.playOut, p)];
      final library = _library, positions = _positions;
      final got = await Future.wait([
        for (var i = 0; i < 6; i++)
          Isolate.run(() {
            final batcher = Batcher.at(NativeLibrary(library), address);
            return [
              // Each starts elsewhere, so that different positions meet.
              for (var n = 0; n < positions.length; n++)
                _play(
                  batcher.playOut,
                  positions[(n + i * 10) % positions.length],
                ),
            ];
          }),
      ]);
      for (var i = 0; i < got.length; i++) {
        for (var n = 0; n < positions.length; n++) {
          expect(got[i][n], expected[(n + i * 10) % positions.length]);
        }
      }
    });
  }, skip: noRust);

  test('calls that wait at the same time are answered as one batch', () async {
    final native = FastNet(NativeLibrary(_library), quickNet());
    // Takes 20 ms for each batch: the other isolates' calls wait meanwhile.
    final address = Batcher.card(native, _card, 'slow').address;
    final positions = _positions.take(6).toList();
    final expected = [for (final p in positions) _play(native.playOut, p)];
    final library = _library;
    final got = await Future.wait([
      for (var i = 0; i < 6; i++)
        Isolate.run(() {
          final batcher = Batcher.at(NativeLibrary(library), address);
          return [for (final p in positions) _play(batcher.playOut, p)];
        }),
    ]);
    expect(got, everyElement(expected));
    final mostPieces = DynamicLibrary.open(_card)
        .lookupFunction<Size Function(), int Function()>('card_most_pieces');
    expect(mostPieces(), greaterThan(1));
  }, skip: noCard);

  group('search_games', () {
    test('records every decision, the seed last', () async {
      final (code, text, errors) = await record('plain');
      expect((code, errors), (0, ''));
      expect(text, contains('2/2 games'));
      expect(text, isNot(contains('batch')));
      final records = [
        for (final r in _records('${_temp.path}/plain'))
          [for (final v in r.split(' ')) double.parse(v)],
      ];
      expect({for (final r in records) r.last}, {16000060, 16000061});
      var searched = 0;
      for (final r in records) {
        final values = r.sublist(netInputs, netInputs + netOutputs);
        expect(
          values.every((v) => v == -1 || v == -2 || v >= 0 && v <= 1),
          isTrue,
        );
        expect(values.where((v) => v != -2).length, greaterThan(1));
        // The move it chose is legal, and was played out if any was.
        final chosen = values[r[r.length - 2].toInt()];
        expect(chosen, isNot(-2));
        if (values.any((v) => v >= 0)) {
          expect(chosen, greaterThanOrEqualTo(0));
          searched++;
        }
      }
      expect(searched, greaterThan(20));
    }, skip: noRust);

    test('records the same through the card', () async {
      expect((await record('alone')).$1, 0);
      final (code, text, errors) = await record('card', device: 'cpu', jobs: 4);
      expect((code, errors), (0, ''));
      expect(text, contains('average batch'));
      expect(_records('${_temp.path}/card'), _records('${_temp.path}/alone'));
    }, skip: noCard);

    test('refuses a device it does not know', () async {
      final (code, _, errors) = await record('x', device: 'gpu');
      expect(code, 64);
      expect(errors, contains('NET_DEVICE'));
    });

    test('refuses seeds from 2^24', () async {
      final errors = StringBuffer();
      final args = [net, guesser, '2', '${(1 << 24) - 1}', '1', 'x'];
      expect(
        await searchGamesCommand(args, StringBuffer(), errors, const {}),
        64,
      );
      expect('$errors', contains('16777216'));
    });

    test('a failure on the card ends the run with its message', () async {
      final done = await Process.run(
        Platform.resolvedExecutable,
        [
          ...['bin/search_games.dart', net, guesser, '4', '700', '8'],
          '${_temp.path}/fails',
        ],
        environment: {
          'FASTNET': _library,
          'CARDNET': _card,
          'NET_DEVICE': 'cuda',
        },
      ).timeout(const Duration(seconds: 60));
      expect(done.exitCode, 1);
      expect(done.stderr, contains('out of memory (pretended)'));
    }, skip: noCard);
  });

  group('record_worksheets', () {
    Future<(int, String, String)> run(
      List<String> args, {
      int judgeDeals = 40,
    }) async {
      final text = StringBuffer(), errors = StringBuffer();
      final code = await recordWorksheetsCommand(
        args,
        text,
        errors,
        {'FASTNET': _library},
        // Fewer than in a real run, which takes long.
        deals: 30,
        judgeDeals: judgeDeals,
      );
      return (code, '$text', '$errors');
    }

    Future<String> write(String name, {int jobs = 3, int? judgeEvery}) async {
      final out = '${_temp.path}/$name';
      final (code, text, errors) = await run([
        ...[net, guesser, '3', '16000060', '$jobs', '$out.jsonl'],
        if (judgeEvery != null) '$judgeEvery',
      ]);
      expect((code, errors), (0, ''));
      expect(text, contains('3/3 games'));
      expect(text.trim().split('\n').last, contains('left out'));
      final temporary = Directory(_temp.path)
          .listSync()
          .where((f) => f.path.endsWith('.part'));
      expect(temporary, isEmpty);
      return out;
    }

    List<Map<String, Object?>> lines(String path) => [
      for (final line in File(path).readAsLinesSync())
        jsonDecode(line) as Map<String, Object?>,
    ];

    /// The steps with a sheet, and the sheets.
    List<(List<Object?>, Map<String, Object?>)> sheets(String out) => [
      for (final hand in lines('$out.jsonl'))
        for (final step in hand['steps']! as List)
          if (step case {
            'do': final List<Object?> move,
            'sheet': final Map<String, Object?> sheet,
          })
            (move, sheet),
    ];

    test('record_worksheets writes the same files with 1 and 3 jobs', () async {
      final one = await write('one', jobs: 1, judgeEvery: 5);
      final three = await write('three', judgeEvery: 5);
      for (final end in ['.jsonl', '.positions.jsonl']) {
        final text = File('$one$end').readAsStringSync();
        expect(text, isNotEmpty);
        expect(File('$three$end').readAsStringSync(), text);
      }
      final order = [
        for (final line in lines('$three.jsonl'))
          [line['seed'], line['hand'], line['seat']].cast<int>(),
      ];
      expect({for (final o in order) o[0]}, {16000060, 16000061, 16000062});
      int key(List<int> o) => (o[0] * 1000 + o[1]) * 2 + o[2];
      expect(order.map(key), [...order.map(key)]..sort());
    });

    test('every sheet has 2 to 4 candidates, or up to 6 with a knock, and the '
        'move with the highest chance', () async {
      final out = await write('plain_sheets');
      final all = sheets(out);
      expect(all.length, greaterThan(20));
      for (final (move, sheet) in all) {
        final moves = sheet['moves']! as List;
        final chances = (sheet['chances']! as List).cast<double>();
        final knock = moves.any((m) => (m as List).first == 'knock');
        expect(moves.length, inInclusiveRange(2, knock ? 6 : 4));
        expect(sheet['facts'], hasLength(moves.length));
        expect(chances, hasLength(moves.length));
        expect(chances, everyElement(inInclusiveRange(0, 1)));
        final best = chances.reduce((a, b) => a > b ? a : b);
        expect(move, moves[chances.indexOf(best)]);
        expect(sheet.containsKey('judge'), isFalse);
      }
      expect(lines('$out.positions.jsonl'), hasLength(all.length));
    });

    test('judge covers every legal move; its positions file is read by '
        'readPositionLines with values', () async {
      final out = await write('judged', judgeEvery: 4);
      // By hand and seat, as the worksheets are, not by move.
      final judged = <String, List<Map<String, Object?>>>{};
      for (final hand in lines('$out.jsonl')) {
        for (final step in hand['steps']! as List) {
          if (step case {
            'sheet': {'judge': final Map<String, Object?> judge},
          }) {
            judged
                .putIfAbsent(
                  '${hand['seed']} ${hand['hand']} ${hand['seat']}',
                  () => [],
                )
                .add(judge);
          }
        }
      }
      final path = '$out.positions.jsonl';
      final positions = await readPositionLines(
        path,
        File(path).openRead(),
        labels: Labels.valuesAndErrors,
      ).toList();
      expect(positions, isNotEmpty);
      for (final PositionLine(:state, :legal, :values, :stdErrors)
          in positions) {
        final judge = judged['${state.seed} ${state.handNo} ${state.turn}']!
            .removeAt(0);
        expect(judge['moves'], hasLength(legal.length));
        expect(judge['facts'], hasLength(legal.length));
        final chances = (judge['chances']! as List).cast<double>();
        expect(values!.values, [for (final c in chances) c * 100]);
        expect(stdErrors!.values, everyElement(0));
      }
      expect(judged.values.expand((left) => left), isEmpty);
    });

    test('the judge plays on other deals than the candidates', () async {
      final out = '${_temp.path}/other_deals';
      // As many deals for both: on the same ones all chances would be equal.
      final (code, _, errors) = await run([
        ...[net, guesser, '1', '16000060', '1', '$out.jsonl', '1'],
      ], judgeDeals: 30);
      expect((code, errors), (0, ''));
      var different = 0;
      for (final (_, sheet) in sheets(out)) {
        final judge = sheet['judge']! as Map<String, Object?>;
        final chances = {
          for (final (i, move) in (judge['moves']! as List).indexed)
            '$move': (judge['chances']! as List)[i],
        };
        for (final (i, move) in (sheet['moves']! as List).indexed) {
          expect(chances, contains('$move'));
          if (chances['$move'] != (sheet['chances']! as List)[i]) different++;
        }
      }
      expect(different, greaterThan(0));
    });

    test('a wrong number of arguments gives the usage and 64', () async {
      for (final args in [
        [net, guesser, '1', '1', '1'],
        [net, guesser, '1', '1', '1', 'x.jsonl', '5', '6'],
      ]) {
        final (code, _, errors) = await run(args);
        expect(code, 64);
        expect(errors, contains('usage: record_worksheets'));
      }
    });

    test('no jobs, judging every 0th or another ending is refused', () async {
      for (final args in [
        ['1', '1', '0', 'x.jsonl'],
        ['1', '1', '1', 'x.jsonl', '0'],
        ['1', '1', '1', 'x.txt'],
      ]) {
        expect((await run([net, guesser, ...args])).$1, 64);
      }
    });
  }, skip: noRust);

  test('without a usable card the batcher is refused with the reason', () {
    final native = FastNet(NativeLibrary(_library), quickNet());
    expect(
      () => Batcher.card(native, _card, 'none'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('no usable card'),
        ),
      ),
    );
  }, skip: noCard);

  group('playout_check', () {
    Future<(int, String, String)> check(List<String> args) async {
      final text = StringBuffer(), errors = StringBuffer();
      final code = await playoutCheckCommand(args, text, errors, {
        'FASTNET': _library,
        'CARDNET': _card,
        'NET_DEVICE': 'cpu',
      });
      return (code, '$text', '$errors');
    }

    test('same: prints the share of playouts with the same moves', () async {
      final (code, text, errors) = await check(['same', net, '1']);
      expect((code, errors), (0, ''));
      expect(text, contains('100.00%'));
    });

    test('speed: both ways, the average batch and the network', () async {
      final (code, text, errors) = await check([
        ...['speed', net, guesser, '8', '4'],
      ]);
      expect((code, errors), (0, ''));
      expect('games per hour'.allMatches(text), hasLength(2));
      expect(text, contains('average batch'));
      expect(text, contains('network'));
    });
  }, skip: noCard);

  test('99.5% of the same playouts are enough, less are not', () {
    expect(enoughTheSame(995, 1000), isTrue);
    expect(enoughTheSame(994, 1000), isFalse);
    expect(enoughTheSame(0, 0), isFalse);
  });
}
