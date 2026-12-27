// The levels of gin-bot (bin/src/gin_bot/) and their search with native
// playouts. Needs rustc for the parts with native code.
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';
import 'dart:isolate';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/rollout.dart';
import 'package:gin_engine/src/rollout_moves.dart';
import 'package:gin_engine/src/win_chances.dart';
import 'package:test/test.dart';

import '../bin/src/fast_net.dart';
import '../bin/src/gin_bot/levels.dart';
import '../bin/src/gin_bot/native_deals.dart';
import '../bin/src/playouts.dart';
import 'look_ahead/net_files.dart';
import 'look_ahead/nets.dart';

// A folder with a space in its name, as a user's may have.
final _temp = Directory.systemTemp.createTempSync('gin_bot levels');
final _library = '${_temp.path}/libfastnet.so';

bool _hasRust() {
  try {
    return Process.runSync('rustc', ['--version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

/// Plays the deals of [part] out in Dart and tells whether a hand ends with
/// big gin, which the native code scores as gin.
bool _endsWithBigGin(
  DealsPart part,
  NetWeights playouts,
  NetWeights dealing,
  int seed,
) {
  final (:seen, :legal, :moves, :from, :count) = part;
  final dealer = ViewDealer(
    seen,
    dealing,
    seed: NetSearchPlayer.dealSeed(seed, seen.view),
  );
  final choose = netMoves(playouts);
  for (var n = from; n < from + count; n++) {
    final (:hand, :stock) = dealer.deal(n);
    for (final first in moves) {
      final played = FastHand.of(
        seen,
        legal,
        opponent: hand,
        stock: stock,
        forNetwork: true,
      );
      for (var m = netActionIndex(first); ; m = choose(played)) {
        if (m == NetOutput.bigGin.start) return true;
        played.play(m);
        if (played.points != null) break;
      }
    }
  }
  return false;
}

/// Goes big gin or gin when it is offered, plays the first move otherwise, and
/// keeps what it was offered.
final class _Offered implements Player {
  final offers = <List<Action>>[];

  @override
  String get name => 'offered';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    offers.add(legal);
    return Decision(
      legal.whereType<BigGin>().firstOrNull ??
          legal.whereType<Gin>().firstOrNull ??
          legal.first,
    );
  }
}

void main() {
  final noRust = _hasRust()
      ? null
      : 'rustc is missing: search with native playouts NOT tested';
  if (noRust != null) print(noRust);

  setUpAll(() {
    if (noRust == null) {
      final done = Process.runSync('rustc', [
        ...['--edition', '2021', '-O', '-C', 'target-cpu=native'],
        ...['-C', 'panic=abort', '--crate-type', 'cdylib'],
        ...['bin/native/playout.rs', '-o', _library],
      ]);
      if (done.exitCode != 0) fail('rustc: ${done.stderr}');
    }
    writeBinaryNet('${_temp.path}/net512-r1.bin', quickNet());
    writeBinaryNet(
      '${_temp.path}/net1024-r4.bin',
      randomNet(netInputs, netOutputs, 3),
    );
    writeBinaryNet(
      '${_temp.path}/hand-deal.bin',
      twoLayers(dealInputs, dealOutputs, 4),
    );
  });
  tearDownAll(() => _temp.deleteSync(recursive: true));

  group('nativeDeals', () {
    const seed = 5;
    final net = quickNet();
    final dealing = twoLayers(dealInputs, dealOutputs, 4);

    NetSearchPlayer player(DealsWork? work, {int cores = 1}) => NetSearchPlayer(
      net: net,
      dealing: dealing,
      seed: seed,
      deals: 8,
      mostDeals: 32,
      work: work,
      cores: cores,
    );
    DealsWork native() => nativeDeals(
      playouts: FastNet(NativeLibrary(_library), net),
      dealing: dealing,
      table: WinChances.careful,
      seed: seed,
    );

    test('gives the moves and win chances of the playouts in Dart', () async {
      final work = native();
      var same = 0, searched = 0, bigGin = 0;
      for (final p in playoutPositions(firstSeed: 1, deals: 1).take(40)) {
        final parts = <DealsPart>[];
        final view = p.seen.view;
        final got = await player((part) {
          parts.add(part);
          return work(part);
        }).lookAhead(view, p.legal);
        if (parts.any((part) => _endsWithBigGin(part, net, dealing, seed))) {
          bigGin++;
          continue;
        }
        final dart = await player(null).lookAhead(view, p.legal);
        expect(got.move, dart.move);
        expect(got.winChances, dart.winChances);
        same++;
        if (parts.isNotEmpty) searched++;
      }
      print(
        '$same of 40 positions compared, $searched of them played out; '
        '$bigGin left out: a playout in Dart ends with big gin',
      );
      expect(same + bigGin, 40);
      expect(searched, greaterThan(15));
    });

    test('works in several isolates, which share the network', () async {
      final work = native();
      final p = playoutPositions(
        firstSeed: 1,
        deals: 1,
      ).firstWhere((p) => p.legal.length > 5);
      final one = await player(work).lookAhead(p.seen.view, p.legal);
      final three = await player(
        work,
        cores: 3,
      ).lookAhead(p.seen.view, p.legal);
      expect(one.winChances, isNotEmpty);
      expect(three.move, one.move);
      expect(three.winChances, one.winChances);
    });
  }, skip: noRust);

  group('Level', () {
    test('has a number, a network and a search', () {
      expect(
        [for (final l in Level.values) (l.number, l.network, l.search)],
        [
          (1, 'net512-r1', 'no search'),
          (2, 'net512-r1', '60–960 deals'),
          (3, 'net1024-r4', '120–1,920 deals'),
        ],
      );
    });

    test('1 plays the favourite of its network, without the library', () async {
      final folder = Directory('${_temp.path}/only net')..createSync();
      File('${_temp.path}/net512-r1.bin')
          .copySync('${folder.path}/net512-r1.bin');
      final bot = levelPlayer(Level.one, BotFiles(folder.path), seed: 1);
      final net = NetPlayer.withWeights(quickNet());
      for (final p in playoutPositions(firstSeed: 1, deals: 1).take(40)) {
        expect(
          (await bot.decide(p.seen.view, p.legal)).action,
          net.decideNow(p.seen.view, p.legal).action,
        );
      }
    });

    test('2 and 3 search with their networks and settings', () {
      final files = BotFiles(_temp.path);
      NetSearchPlayer search(Level level) =>
          levelPlayer(level, files, seed: 7) as NetSearchPlayer;
      final two = search(Level.two), three = search(Level.three);
      expect((two.deals, two.mostDeals, two.mostMoves), (60, 960, 4));
      expect((three.deals, three.mostDeals, three.mostMoves), (120, 1920, 8));
      expect((two.table, three.table), (WinChances.careful, WinChances.neural));
      expect((two.seed, three.seed), (7, 7));
      expect([two.work, three.work], everyElement(isNotNull));
      expect(two.net.toLayers(), hasLength(2));
      expect(three.net.toLayers(), hasLength(1));
      expect(two.dealing, same(three.dealing));
    }, skip: noRust);

    test('2 and 3 play the deals out with their own networks, table and '
        'seed', () {
      final files = BotFiles(_temp.path);
      final p = playoutPositions(
        firstSeed: 1,
        deals: 1,
      ).firstWhere((p) => p.legal.length > 5);
      for (final (level, net, table) in [
        (Level.two, quickNet(), WinChances.careful),
        (Level.three, randomNet(netInputs, netOutputs, 3), WinChances.neural),
      ]) {
        final bot = levelPlayer(level, files, seed: 7) as NetSearchPlayer;
        final part = (
          seen: p.seen,
          legal: p.legal,
          moves: p.legal,
          from: 3,
          count: 20,
        );
        final expected = nativeDeals(
          playouts: FastNet(NativeLibrary(_library), net),
          dealing: twoLayers(dealInputs, dealOutputs, 4),
          table: table,
          seed: 7,
        );
        expect(bot.work!(part), expected(part), reason: level.name);
      }
    }, skip: noRust);

    test('another isolate gets the files as they were loaded', () async {
      final folder = Directory('${_temp.path}/loaded once')..createSync();
      for (final name in ['net512-r1.bin', 'hand-deal.bin', 'libfastnet.so']) {
        File('${_temp.path}/$name').copySync('${folder.path}/$name');
      }
      final files = BotFiles(folder.path);
      final view = playoutPositions(firstSeed: 1, deals: 1).first.seen.view;
      final legal = <Action>[
        TakeUpcard(view.discardPile.last),
        const PassUpcard(),
      ];
      final here = levelPlayer(Level.two, files, seed: 7) as NetSearchPlayer;
      final expected = await here.lookAhead(view, legal);
      // Without its files, so that nothing can be loaded a second time.
      File('${folder.path}/net512-r1.bin').deleteSync();
      File('${folder.path}/hand-deal.bin').deleteSync();
      final look = await Isolate.run(() {
        final there = levelPlayer(Level.two, files, seed: 7) as NetSearchPlayer;
        return there.lookAhead(view, legal);
      });
      expect(look.move, expected.move);
      expect(look.winChances, expected.winChances);
    }, skip: noRust);

    test('names the file that is missing', () {
      final empty = Directory('${_temp.path}/empty')..createSync();
      final missing = throwsA(
        isA<FileSystemException>().having(
          (e) => '$e',
          'text',
          contains(empty.path),
        ),
      );
      for (final level in Level.values) {
        expect(
          () => levelPlayer(level, BotFiles(empty.path), seed: 1),
          missing,
          reason: level.name,
        );
      }
    });

    test('names the library if only that is missing', () {
      final folder = Directory('${_temp.path}/no library')..createSync();
      for (final name in ['net512-r1.bin', 'hand-deal.bin']) {
        File('${_temp.path}/$name').copySync('${folder.path}/$name');
      }
      expect(
        () => levelPlayer(Level.two, BotFiles(folder.path), seed: 1),
        throwsA(
          isA<FileSystemException>().having(
            (e) => e.path,
            'path',
            '${folder.path}/libfastnet.so',
          ),
        ),
      );
    });
  });

  test('ContestRules goes gin with 11 melded cards and does not offer big '
      'gin', () async {
    final view = PlayerView(
      seat: 0,
      hand: Card.parseAll('A♠ 2♠ 3♠ 4♠ 7♥ 7♦ 7♣ 10♥ J♥ Q♥ K♥'),
      discardPile: Card.parseAll('5♦'),
      stockCount: 30,
      history: const [
        (seat: 0, action: PassUpcard()),
        (seat: 1, action: PassUpcard()),
        (seat: 0, action: DrawStock()),
      ],
      scores: const [0, 0],
      phase: Phase.discard,
      handNo: 1,
      takenThisTurn: null,
    );
    final legal = <Action>[
      for (final card in view.hand) Discard(card),
      Gin(Card.parse('A♠')),
      const BigGin(),
    ];
    final player = _Offered();
    final rules = ContestRules(player);
    expect((await rules.decide(view, legal)).action, Gin(Card.parse('A♠')));
    expect(player.offers.single, legal.where((a) => a is! BigGin));
    expect(rules.name, 'offered');
  });
}
