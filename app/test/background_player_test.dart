import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/background_player.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/net_asset.dart';
import 'package:gin_engine/gin_engine.dart';

/// The weights of [asset], read from its file, without the app's asset list.
Future<NetWeights> Function() _file(NetAsset asset) =>
    () async => NetWeights.fromBytes(
      File(asset.path).readAsBytesSync(),
      inputs: asset.inputs,
      outputs: asset.outputs,
    );

final _nets = [_file(NetAsset.neuralBot), _file(NetAsset.handDeal)];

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
BackgroundPlayer<NetSearchPlayer> _search({
  int deals = 20,
  int mostDeals = 40,
  List<Future<NetWeights> Function()>? nets,
}) => BackgroundPlayer(
  name: 'search',
  seed: 11,
  nets: nets ?? _nets,
  newPlayer: _searching(deals, mostDeals),
);

/// The same player as [_search]'s, in the isolate of the test.
Future<NetSearchPlayer> _engineSearch() async =>
    _searching(20, 40)(11, [for (final load in _nets) await load()]);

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
    test("as the engine's Teacher does, meta included, while the screen "
        'goes on', () async {
      expect(startLegal.length, greaterThan(1));
      final (d, ticks) = await _countingTicks(
        newTeacherPlayer(seed: 11).decide(startView, startLegal),
      );
      final expected = TeacherPlayer(seed: 11).decideNow(startView, startLegal);
      expect(d.action, expected.action);
      expect(d.meta, expected.meta);
      expect(d.meta, isNotEmpty);
      expect(ticks, greaterThan(3));
    });

    test('as NetSearchPlayer does, while the screen goes on', () async {
      final engine = await _engineSearch();
      final (view, legal) = _position(engine);
      final (d, ticks) = await _countingTicks(_search().decide(view, legal));
      final expected = await engine.decide(view, legal);
      expect(d.action, expected.action);
      expect(d.meta, expected.meta);
      expect(ticks, greaterThan(3));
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
      final [net, dealing] = [for (final load in _nets) await load()];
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
      final loading = Completer<NetWeights>();
      final stop = Completer<void>();
      final look = _search(
        deals: 1000000,
        mostDeals: 1000000,
        nets: [() => loading.future, _nets[1]],
      ).lookAhead(view, legal, stop: stop.future);
      stop.complete();
      await pumpEventQueue();
      loading.complete(await _nets[0]());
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
    // There is nothing to choose from.
    await expectLater(
      newTeacherPlayer(seed: 1).decide(startView, []),
      throwsA(
        isA<RemoteError>().having((e) => '$e', 'text', contains('Bad state')),
      ),
    );
  });

  test('weights that do not load are told to whoever asked', () async {
    final search = _search(nets: [() async => throw StateError('no weights')]);
    await expectLater(search.decide(startView, startLegal), throwsStateError);
  });

  test('a single legal move is the answer, without loading weights or '
      'making the player', () async {
    const only = PassUpcard();
    final search = BackgroundPlayer<NetSearchPlayer>(
      name: 'search',
      nets: [() => throw StateError('loaded')],
      newPlayer: (_, _) => throw StateError('made'),
    );
    expect((await search.decide(startView, [only])).action, only);
    final look = await search.lookAhead(startView, [only], stop: never);
    expect(look!.move, only);
    expect(look.winChances, isEmpty);
    final teacher = await newTeacherPlayer().decide(startView, [only]);
    expect(teacher.action, only);
  });

  test('without a seed, each takes a random one', () {
    expect({for (var i = 0; i < 5; i++) newTeacherPlayer().seed}.length, 5);
    expect(
      {for (var i = 0; i < 5; i++) newThinkingNeuralPlayer().seed}.length,
      5,
    );
  });

  test('sends nothing of the app to the isolate', () async {
    // A port cannot be sent: this fails if the loaders went along.
    final port = ReceivePort();
    addTearDown(port.close);
    final engine = await _engineSearch();
    final (view, legal) = _position(engine);
    final d = await _search(
      nets: [
        () async {
          expect(port.sendPort, isNotNull);
          return engine.net;
        },
        _nets[1],
      ],
    ).decide(view, legal);
    expect(d.action, (await engine.decide(view, legal)).action);
  });

  test('the bots of the catalog are named by their ids, as in the engine', () {
    for (final (id, player) in [
      ('teacher', isA<BackgroundPlayer<TeacherPlayer>>()),
      ('neural-search', isA<BackgroundPlayer<NetSearchPlayer>>()),
    ]) {
      expect(
        botById(id)!.newPlayer(),
        player.having((p) => p.name, 'name', id),
      );
    }
  });
}
