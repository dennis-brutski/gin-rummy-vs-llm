import 'dart:convert';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:test/test.dart';

import 'support/fake_client.dart';

/// A decision of model A's game, as match.dart logs it.
typedef _Logged = ({GameState before, List<Action> legal, String action});

/// Every decision of the Greedy against Careful game with [seed], over one
/// hand, as model A's.
Future<List<_Logged>> _decisions(int seed) async {
  final decisions = <_Logged>[];
  await playGame(
    [GreedyPlayer(), CarefulPlayer()],
    seed,
    maxHands: 1,
    onDecision: (before, _, legal, d) =>
        decisions.add((before: before, legal: legal, action: d.action.id)),
  );
  return decisions;
}

/// The `type: decision` record DecisionLog writes for [d].
Map<String, Object?> _record(_Logged d) {
  late String line;
  DecisionLog(
    write: (l) => line = l,
    now: () => DateTime.utc(2026),
    gameId: 'g',
  ).onDecision(
    d.before,
    d.before.turn,
    d.legal,
    Decision(
      d.legal.firstWhere((a) => a.id == d.action),
      meta: const {'model': 'a', 'provider': 'llama.cpp'},
    ),
  );
  return jsonDecode(line) as Map<String, Object?>;
}

/// B's score-mode reply choosing [id].
LlmReply _pick(String id) => LlmReply(raw: 'A', action: id);

/// A legal move of [d] other than A's.
String _other(_Logged d) => d.legal.firstWhere((a) => a.id != d.action).id;

DecisionPositions _read(Iterable<_Logged> ds) {
  final positions = DecisionPositions();
  for (final d in ds) {
    positions.add(_record(d));
  }
  return positions;
}

void main() {
  late List<_Logged> game;
  late List<_Logged> choices;
  setUpAll(() async {
    game = await _decisions(3);
    choices = [
      for (final d in game)
        if (d.legal.length > 1) d,
    ];
  });

  test('a position where B plays A\'s move is not kept, '
      'one where B plays another legal move is', () async {
    final agree = choices[0];
    final differ = choices[1];
    final client = FakeLlmClient([_pick(agree.action), _pick(_other(differ))]);
    final result = await findDisagreements(
      _read([agree, differ]).positions,
      client,
      withRules: false,
    );
    expect(result.lines, [positionJson(differ.before, differ.legal)]);
    expect(result.scored, 2);
    expect(result.total, 1);
  });

  test('B is asked in score mode, with the rules setting and the game seed '
      'of the record', () async {
    final d = choices.first;
    final client = FakeLlmClient([_pick(d.action)]);
    await findDisagreements(_read([d]).positions, client, withRules: false);
    final request = client.requests.single;
    expect(request.mode, AnswerMode.score);
    final view = viewFor(d.before, d.before.turn);
    expect(request.seed, shuffleSeedFor(d.before.seed, view));
    expect(
      request.prompt.user,
      buildPrompt(
        view,
        d.legal,
        mode: AnswerMode.score,
        shuffleSeed: request.seed,
        withRules: false,
      ).user,
    );
  });

  test('positions with one legal action are skipped and a repeated '
      'position is scored and kept once', () async {
    final forced = game.firstWhere((d) => d.legal.length == 1);
    final d = choices.first;
    final positions = _read([forced, d, d]);
    expect(positions.read, 3);
    expect(positions.single, 1);
    expect(positions.duplicates, 1);
    final client = FakeLlmClient([_pick(_other(d))]);
    final result = await findDisagreements(
      positions.positions,
      client,
      withRules: false,
    );
    expect(client.requests, hasLength(1));
    expect(result.scored, 1);
    expect(result.lines, [positionJson(d.before, d.legal)]);
  });

  test('records of other types are skipped', () {
    final positions = DecisionPositions()
      ..add({'type': 'game', 'game_id': 'g', 'seed': 3});
    expect(positions.read, 0);
    expect(positions.positions, isEmpty);
  });

  test('a record with an evaluation seed throws', () async {
    final eval = (await _decisions(9000000)).first;
    expect(
      () => DecisionPositions().add(_record(eval)),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('a record without its action throws', () {
    expect(
      () => DecisionPositions().add(_record(choices.first)..remove('action')),
      throwsA(isA<FormatException>()),
    );
  });

  test('a record whose action is not legal throws', () {
    expect(
      () => DecisionPositions().add(_record(choices.first)..['action'] = 'x'),
      throwsA(isA<FormatException>()),
    );
  });

  test('counts disagreements by kind and fallbacks', () async {
    final draw = choices.firstWhere(
      (d) => decisionKindOf(d.before.phase, d.legal) == DecisionKind.draw,
    );
    final discards = choices
        .where(
          (d) =>
              decisionKindOf(d.before.phase, d.legal) == DecisionKind.discard,
        )
        .take(2)
        .toList();
    expect(discards, hasLength(2));
    // A position where the fallback, Greedy, plays another move than A: the
    // fallback still counts as no disagreement.
    _Logged? differs;
    final others = [
      for (var seed = 4; seed < 20; seed++)
        for (final d in await _decisions(seed))
          if (d.legal.length > 1) d,
    ];
    for (final d in others) {
      final greedy = await GreedyPlayer().decide(
        viewFor(d.before, d.before.turn),
        d.legal,
      );
      if (greedy.action.id != d.action) {
        differs = d;
        break;
      }
    }
    expect(differs, isNotNull);
    discards.add(differs!);
    final positions = _read([draw, ...discards]);
    final client = FakeLlmClient([
      _pick(_other(draw)),
      _pick(_other(discards[0])),
      _pick(_other(discards[1])),
      // B's answers are not legal twice: the fallback decides.
      Exception('down'),
      Exception('down'),
    ]);
    final result = await findDisagreements(
      positions.positions,
      client,
      withRules: true,
    );
    expect(result.scored, 4);
    expect(result.total, 3);
    expect(result.byKind, {
      DecisionKind.draw: 1,
      DecisionKind.discard: 2,
      DecisionKind.knockOrGin: 0,
    });
    expect(result.stats.moves, 4);
    expect(result.stats.fallbacks, 1);
    expect(result.lines, [
      for (final d in [draw, ...discards.take(2)])
        positionJson(d.before, d.legal),
    ]);
  });
}
