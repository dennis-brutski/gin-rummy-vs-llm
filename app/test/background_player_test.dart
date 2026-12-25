import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/background_player.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/net_asset.dart';
import 'package:gin_app/src/models/search_isolate.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart' show DecisionOutcome;

/// The weights of an asset, read from its file, without the app's asset list.
class _FileNet implements NetSource {
  _FileNet(this.asset, {this.before});

  final NetAsset asset;

  /// Runs before each read, which fails if this does.
  Future<void> Function()? before;

  /// How often the file was read.
  int reads = 0;

  @override
  int get inputs => asset.inputs;
  @override
  int get outputs => asset.outputs;

  @override
  Future<ByteData> bytes() async {
    reads++;
    await before?.call();
    return ByteData.sublistView(File(asset.path).readAsBytesSync());
  }
}

/// Bytes that are no network.
class _BrokenNet implements NetSource {
  @override
  int get inputs => netInputs;
  @override
  int get outputs => netOutputs;
  @override
  Future<ByteData> bytes() async => ByteData(100);
}

final _nets = [_FileNet(NetAsset.neuralBot), _FileNet(NetAsset.handDeal)];

/// The weights of [nets], for a player in the isolate of the test.
Future<List<NetWeights>> _parsed(List<NetSource> nets) async => [
  for (final net in nets)
    NetWeights.fromBytes(
      Uint8List.sublistView(await net.bytes()),
      inputs: net.inputs,
      outputs: net.outputs,
    ),
];

NetSearchPlayer Function(int seed, List<NetWeights> nets) _searching(
  int deals,
  int mostDeals,
) =>
    (seed, nets) => NetSearchPlayer(
      net: nets[0],
      dealing: nets[1],
      seed: seed,
      deals: deals,
      mostDeals: mostDeals,
    );

/// A runner of the engine's [NetSearchPlayer].
BackgroundPlayer _search({
  int deals = 20,
  int mostDeals = 40,
  List<NetSource>? nets,
  NewSearchPlayer? newPlayer,
  SearchIsolate? isolate,
}) => BackgroundPlayer(
  name: 'search',
  seed: 11,
  nets: nets ?? _nets,
  newPlayer: newPlayer ?? _searching(deals, mostDeals),
  isolate: isolate,
);

/// The Mega bot's networks with few deals.
NetSearchPlayer _smallMega(int seed, List<NetWeights> nets) => NetSearchPlayer(
  net: nets[0],
  playouts: nets[1],
  dealing: nets[2],
  seed: seed,
  deals: 20,
  mostDeals: 40,
  cores: 2,
);

/// The weights [_tellsIfKept] got last, in the isolate it ran in.
NetWeights? _last;

/// Fails, telling whether it got the very weights it got the last time.
NetSearchPlayer _tellsIfKept(int seed, List<NetWeights> nets) {
  final kept = identical(_last, nets[0]);
  _last = nets[0];
  throw StateError('kept: $kept');
}

/// Ends the isolate it is called in.
NetSearchPlayer _ends(int seed, List<NetWeights> nets) => Isolate.exit();

/// Decides once in the background and then lives on. Tells [port] when the
/// search isolate works, when the decision is made, and when the search
/// isolate is gone.
Future<void> _decidesAndStays(SendPort port) async {
  final start = newGame(4);
  await _search(
    newPlayer: (seed, nets) {
      Isolate.current.addOnExitListener(port, response: 'gone');
      port.send('works');
      return _searching(20, 40)(seed, nets);
    },
  ).decide(viewFor(start, start.turn), legalActions(start));
  port.send('decided');
}

Matcher _remoteError(String text) =>
    throwsA(isA<RemoteError>().having((e) => '$e', 'text', contains(text)));

/// The same player as [_search]'s, in the isolate of the test.
Future<NetSearchPlayer> _engineSearch() async =>
    _searching(20, 40)(11, await _parsed(_nets));

/// The first position of a game that needs [player]'s search.
(PlayerView, List<Action>) _position(NetSearchPlayer player) {
  final net = NetPlayer.withWeights(player.net);
  var s = newGame(4);
  while (true) {
    final view = viewFor(s, s.turn);
    final legal = legalActions(s);
    if (legal.length > 1 && player.compared(view, legal).length > 1) {
      return (view, legal);
    }
    s = apply(s, net.decideNow(view, legal).action);
  }
}

/// How often a timer of the test's isolate fired while [work] ran.
Future<(T, int)> _countingTicks<T>(Future<T> work) async {
  var ticks = 0;
  final timer = Timer.periodic(const Duration(milliseconds: 5), (_) => ticks++);
  try {
    return (await work, ticks);
  } finally {
    timer.cancel();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final start = newGame(4);
  final startView = viewFor(start, start.turn);
  final startLegal = legalActions(start);
  final Future<void> never = Completer<void>().future;

  group('decides', () {
    test('as NetSearchPlayer does, while the screen goes on', () async {
      final engine = await _engineSearch();
      final (view, legal) = _position(engine);
      final (d, ticks) = await _countingTicks(_search().decide(view, legal));
      final expected = await engine.decide(view, legal);
      expect(d.action, expected.action);
      expect(d.meta, {
        ...expected.meta,
        'latency_ms': {'total': isA<int>()},
      });
      expect(ticks, greaterThan(3));
    });

    test('timed from the call, the loading of the weights included', () async {
      final (view, legal) = _position(await _engineSearch());
      final d = await _search(
        nets: [
          _FileNet(
            NetAsset.neuralBot,
            before: () =>
                Future<void>.delayed(const Duration(milliseconds: 200)),
          ),
          _nets[1],
        ],
      ).decide(view, legal);
      // A little less, as a timer and a stopwatch may round differently.
      expect(DecisionOutcome.of(d).seconds, greaterThan(0.19));
    });
  });

  group('looks ahead', () {
    test('as NetSearchPlayer does', () async {
      final engine = await _engineSearch();
      final (view, legal) = _position(engine);
      final look = await _search().lookAhead(view, legal, stop: never);
      final expected = await engine.lookAhead(view, legal);
      expect(look!.move, expected.move);
      expect(look.winChances, expected.winChances);
      expect(look.winChances, isNotEmpty);
    });

    test("in the app as NetSearchPlayer does with the engine's "
        'defaults', () async {
      final [net, dealing] = await _parsed(_nets);
      final engine = NetSearchPlayer(net: net, dealing: dealing, seed: 11);
      final (view, legal) = _position(engine);
      final look = await newThinkingNeuralPlayer(seed: 11)
          .lookAhead(view, legal, stop: never);
      final expected = await engine.lookAhead(view, legal);
      expect(look!.move, expected.move);
      expect(look.winChances, expected.winChances);
    });

    test('until it is stopped, and then soon ends without an answer', () async {
      final (view, legal) = _position(await _engineSearch());
      // So many deals that the search would outlast the test.
      final bot = _search(deals: 1000000, mostDeals: 1000000);
      final early = Completer<void>()..complete();
      expect(await bot.lookAhead(view, legal, stop: early.future), isNull);

      final stop = Completer<void>();
      final look = bot.lookAhead(view, legal, stop: stop.future);
      // Early, before the parts start: a part that runs is played to its end.
      await Future<void>.delayed(const Duration(milliseconds: 1));
      stop.complete();
      expect(await look.timeout(const Duration(seconds: 10)), isNull);

      // While it thinks.
      final late = Completer<void>();
      final thinking = bot.lookAhead(view, legal, stop: late.future);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      late.complete();
      expect(await thinking.timeout(const Duration(seconds: 10)), isNull);
    });

    test('no more when stopped before the weights are loaded', () async {
      final (view, legal) = _position(await _engineSearch());
      final loading = Completer<void>();
      final stop = Completer<void>();
      final look = _search(
        deals: 1000000,
        mostDeals: 1000000,
        nets: [
          _FileNet(NetAsset.neuralBot, before: () => loading.future),
          _nets[1],
        ],
      ).lookAhead(view, legal, stop: stop.future);
      stop.complete();
      await pumpEventQueue();
      loading.complete();
      expect(await look.timeout(const Duration(seconds: 10)), isNull);
    });
  });

  test('an error in the isolate reaches whoever asked', () async {
    // The engine refuses a single deal.
    final search = _search(deals: 1);
    final refused = throwsA(
      isA<RemoteError>().having(
        (e) => '$e',
        'text',
        contains('a standard error needs 2'),
      ),
    );
    await expectLater(search.decide(startView, startLegal), refused);
    await expectLater(
      search.lookAhead(startView, startLegal, stop: never),
      refused,
    );
  });

  test('weights that do not load are told to whoever asked', () async {
    final net = _FileNet(
      NetAsset.neuralBot,
      before: () async => throw StateError('no weights'),
    );
    final engine = await _engineSearch();
    final (view, legal) = _position(engine);
    final search = _search(nets: [net, _nets[1]]);
    await expectLater(search.decide(view, legal), throwsStateError);
    // The next decision tries again.
    net.before = null;
    expect(
      (await search.decide(view, legal)).action,
      (await engine.decide(view, legal)).action,
    );
  });

  group('the background isolate', () {
    test('gets the weights once, for every player, and the isolate of the '
        'screen never reads them', () async {
      final asset = NetAsset(
        NetAsset.neuralBot.path,
        inputs: netInputs,
        outputs: netOutputs,
      );
      final nets = [_FileNet(asset), _FileNet(NetAsset.handDeal)];
      final isolate = SearchIsolate();
      final engine = await _engineSearch();
      final (view, legal) = _position(engine);
      final expected = (await engine.decide(view, legal)).action;
      // The opponent and the overlay, also at the same time.
      final (bot, overlay) = (
        _search(nets: nets, isolate: isolate),
        _search(nets: nets, isolate: isolate),
      );
      final both = await Future.wait([
        bot.decide(view, legal),
        overlay.decide(view, legal),
      ]);
      expect([for (final d in both) d.action], [expected, expected]);
      expect((await bot.decide(view, legal)).action, expected);
      expect([for (final net in nets) net.reads], [1, 1]);

      // Not only read once: it is the same network each time.
      for (final kept in [false, true]) {
        await expectLater(
          _search(
            nets: nets,
            isolate: isolate,
            newPlayer: _tellsIfKept,
          ).decide(view, legal),
          _remoteError('kept: $kept'),
        );
      }
      expect(_last, isNull, reason: 'the player was made on this isolate');
    });

    test('is the one that finds out that weights are broken', () async {
      // An error of this isolate would be a FormatException.
      await expectLater(
        _search(nets: [_BrokenNet()]).decide(startView, startLegal),
        _remoteError('do not start with GNN1'),
      );
    });

    test('gives the answers of the engine with the Mega bot\'s '
        'networks', () async {
      final nets = [
        for (final asset in [
          NetAsset.megaMoves,
          NetAsset.megaPlayouts,
          NetAsset.handDeal,
        ])
          _FileNet(asset),
      ];
      final engine = _smallMega(11, await _parsed(nets));
      final (view, legal) = _position(engine);
      final look = await _search(
        nets: nets,
        newPlayer: _smallMega,
      ).lookAhead(view, legal, stop: never);
      final expected = await engine.lookAhead(view, legal);
      expect(look!.move, expected.move);
      expect(look.winChances, expected.winChances);
      expect(look.winChances, isNotEmpty);
    });

    for (final (after, newPlayer, failure) in [
      (
        'an error',
        _searching(1, 40), // The engine refuses a single deal.
        _remoteError('a standard error needs 2'),
      ),
      ('its end', _ends, throwsStateError),
    ]) {
      test('answers again after $after', () async {
        final isolate = SearchIsolate();
        final engine = await _engineSearch();
        final (view, legal) = _position(engine);
        await expectLater(
          _search(
            isolate: isolate,
            newPlayer: newPlayer,
          ).decide(view, legal).timeout(const Duration(seconds: 20)),
          failure,
        );
        expect(
          (await _search(isolate: isolate).decide(view, legal)).action,
          (await engine.decide(view, legal)).action,
        );
      });
    }

    test('answers again after a search was stopped, with the same '
        'weights', () async {
      final nets = [_FileNet(NetAsset.neuralBot), _FileNet(NetAsset.handDeal)];
      final isolate = SearchIsolate();
      final engine = await _engineSearch();
      final (view, legal) = _position(engine);
      final stop = Completer<void>();
      final endless = _search(
        deals: 1000000,
        mostDeals: 1000000,
        nets: nets,
        isolate: isolate,
      ).lookAhead(view, legal, stop: stop.future);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      stop.complete();
      expect(await endless.timeout(const Duration(seconds: 10)), isNull);

      final look = await _search(
        nets: nets,
        isolate: isolate,
      ).lookAhead(view, legal, stop: never);
      final expected = await engine.lookAhead(view, legal);
      expect(look!.move, expected.move);
      expect(look.winChances, expected.winChances);
      expect([for (final net in nets) net.reads], [1, 1]);
    });

    test('ends with the isolate that started it', () async {
      final port = ReceivePort();
      addTearDown(port.close);
      final told = StreamIterator(port.timeout(const Duration(seconds: 20)));
      Future<Object?> next() async {
        expect(await told.moveNext(), isTrue);
        return told.current;
      }

      final screen = await Isolate.spawn(_decidesAndStays, port.sendPort);
      expect(await next(), 'works');
      // It has answered and waits for the next question.
      expect(await next(), 'decided');
      screen.kill(priority: Isolate.immediate);
      expect(await next(), 'gone');
    });
  });

  test('two cores are left to the screen, one to the search', () {
    expect(
      [
        for (final n in [8, 4, 3, 2, 1]) searchCores(n),
      ],
      [6, 2, 1, 1, 1],
    );
  });

  test('a single legal move is the answer, without loading weights or '
      'making the player', () async {
    const only = PassUpcard();
    final search = BackgroundPlayer(
      name: 'search',
      nets: [
        _FileNet(NetAsset.neuralBot, before: () => throw StateError('loaded')),
      ],
      newPlayer: (_, _) => throw StateError('made'),
    );
    final d = await search.decide(startView, [only]);
    expect(d.action, only);
    // Not timed either.
    expect(d.meta, isEmpty);
    final look = await search.lookAhead(startView, [only], stop: never);
    expect(look!.move, only);
    expect(look.winChances, isEmpty);
  });

  test('without a seed, each takes a random one', () {
    expect(
      {for (var i = 0; i < 5; i++) newThinkingNeuralPlayer().seed}.length,
      5,
    );
  });

  test('sends nothing of the app to the isolate', () async {
    // A port cannot be sent: this fails if the sources went along.
    final port = ReceivePort();
    addTearDown(port.close);
    final engine = await _engineSearch();
    final (view, legal) = _position(engine);
    final d = await _search(
      nets: [
        _FileNet(
          NetAsset.neuralBot,
          before: () async => expect(port.sendPort, isNotNull),
        ),
        _nets[1],
      ],
    ).decide(view, legal);
    expect(d.action, (await engine.decide(view, legal)).action);
  });

  test('the thinking bots are named by their ids', () {
    for (final id in ['neural-search', 'mega']) {
      expect(
        botById(id)!.newPlayer(),
        isA<BackgroundPlayer>().having((p) => p.name, 'name', id),
      );
    }
  });
}
