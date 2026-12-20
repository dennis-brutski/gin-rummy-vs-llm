import 'dart:convert';
import 'dart:math';

import 'actions.dart';
import 'bots/careful_player.dart';
import 'bots/greedy_player.dart';
import 'bots/patient_player.dart';
import 'bots/teacher_player.dart';
import 'card.dart';
import 'game.dart';
import 'match.dart';
import 'player.dart';
import 'view.dart';

/// One position as a line of JSON: a random decision, with at least two legal
/// actions, of the Greedy against Careful game with [gameSeed]. Careful has
/// seat 0 in games with an odd seed. The line is [positionJson], labelled by
/// [teacher] if given.
Future<String> positionLine(
  int gameSeed, {
  TeacherPlayer Function(int seed)? teacher,
}) async {
  final decisions = <(GameState, List<Action>)>[];
  final players = [GreedyPlayer(), CarefulPlayer()];
  await playGame(
    gameSeed.isOdd ? players.reversed.toList() : players,
    gameSeed,
    onDecision: (before, _, legal, _) {
      if (legal.length >= 2) decisions.add((before, legal));
    },
  );
  final (s, legal) = decisions[Random(gameSeed).nextInt(decisions.length)];
  return positionJson(s, legal, teacher: teacher);
}

/// Position [s], with [legal] its legal actions, as a line of JSON.
///
/// Cards are text, actions ids, and piles have their top last. `greedy` is the
/// action Greedy picks there. With [teacher], `teacher` is the action of the
/// Teacher it makes from `s.seed`, and `values` and `std_errors` are that
/// Teacher's numbers for every legal action.
String positionJson(
  GameState s,
  List<Action> legal, {
  TeacherPlayer Function(int seed)? teacher,
}) {
  final view = viewFor(s, s.turn);
  final greedy = GreedyPlayer().decideNow(view, legal);
  final taught = teacher?.call(s.seed).decideNow(view, legal);
  return jsonEncode({
    'seed': s.seed,
    'hand_no': s.handNo,
    'dealer': s.dealer,
    'turn': s.turn,
    'phase': s.phase.name,
    'hands': [for (final h in s.hands) _cards(h)],
    'stock': _cards(s.stock),
    'discard_pile': _cards(s.discardPile),
    'scores': s.scores,
    'hands_won': s.handsWon,
    'history': [
      for (final m in s.history) {'seat': m.seat, 'action': m.action.id},
    ],
    'taken_this_turn': s.takenThisTurn?.toString(),
    'legal': [for (final a in legal) a.id],
    'greedy': greedy.action.id,
    if (taught != null) ...{
      'teacher': taught.action.id,
      'values': taught.meta['values'],
      'std_errors': taught.meta['std_errors'],
    },
  });
}

/// The position of a decoded [positionJson] line, with its history, so that
/// `viewFor(s, s.turn)` is what the player saw.
GameState stateFromPositionLine(Map<String, Object?> line) {
  List<Card> cards(Object? texts) => [
    for (final t in texts! as List) Card.parse(t as String),
  ];
  List<int> ints(Object? list) => [for (final n in list! as List) n as int];
  final taken = line['taken_this_turn'] as String?;
  return GameState.debug(
    seed: line['seed']! as int,
    handNo: line['hand_no']! as int,
    dealer: line['dealer']! as int,
    turn: line['turn']! as int,
    phase: Phase.values.byName(line['phase']! as String),
    hands: [for (final h in line['hands']! as List) cards(h)],
    stock: cards(line['stock']),
    discardPile: cards(line['discard_pile']),
    scores: ints(line['scores']),
    handsWon: ints(line['hands_won']),
    history: [
      for (final m in line['history']! as List)
        (
          seat: (m as Map)['seat'] as int,
          action: actionFromId(m['action'] as String),
        ),
    ],
    takenThisTurn: taken == null ? null : Card.parse(taken),
    lastHand: null,
    finalScores: null,
  );
}

/// The players of the training game with [gameSeed], by seat: by
/// `gameSeed % 4`, 0 is Careful against Patient, 1 Patient against Careful,
/// 2 and 3 Careful against Careful. Each plays a random legal move in 10% of
/// its decisions with two or more. Greedy stays out: it is the yardstick.
List<Player> trainingPlayers(int gameSeed) {
  final bots = switch (gameSeed % 4) {
    0 => [CarefulPlayer(), PatientPlayer()],
    1 => [PatientPlayer(), CarefulPlayer()],
    _ => [CarefulPlayer(), CarefulPlayer()],
  };
  return [
    for (final (seat, bot) in bots.indexed)
      _Wandering(bot, Random(gameSeed * 2 + seat)),
  ];
}

/// [_bot], except for a random legal move in 10% of decisions with a choice.
final class _Wandering implements Player {
  _Wandering(this._bot, this._random);

  final Player _bot;
  final Random _random;

  @override
  String get name => _bot.name;

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    if (legal.length >= 2 && _random.nextDouble() < 0.1) {
      return Decision(legal[_random.nextInt(legal.length)]);
    }
    return _bot.decide(view, legal);
  }
}

/// Up to 8 decisions, with at least two legal actions, of the game of
/// [trainingPlayers] with [gameSeed]: drawn at random, in game order.
Future<List<(GameState, List<Action>)>> trainingCandidates(int gameSeed) async {
  final decisions = <(GameState, List<Action>)>[];
  await playGame(
    trainingPlayers(gameSeed),
    gameSeed,
    onDecision: (before, _, legal, _) {
      if (legal.length >= 2) decisions.add((before, legal));
    },
  );
  return _pick(decisions, gameSeed);
}

/// Up to 8 of [player]'s own decisions, with at least two legal actions, of
/// one game against Careful (even [gameSeed]) or Patient (odd), [player] in
/// seat `(gameSeed ~/ 2) % 2`: drawn at random, in game order. The opponent
/// plays without random moves. [onGameEnd], if given, sees the game's record.
Future<List<(GameState, List<Action>)>> playerCandidates(
  Player player,
  int gameSeed, {
  void Function(GameRecord record, int seat)? onGameEnd,
}) async {
  final seat = (gameSeed ~/ 2) % 2;
  final Player opponent = gameSeed.isEven ? CarefulPlayer() : PatientPlayer();
  final decisions = <(GameState, List<Action>)>[];
  final record = await playGame(
    seat == 0 ? [player, opponent] : [opponent, player],
    gameSeed,
    onDecision: (before, turn, legal, _) {
      if (turn == seat && legal.length >= 2) decisions.add((before, legal));
    },
  );
  onGameEnd?.call(record, seat);
  return _pick(decisions, gameSeed);
}

/// Up to 8 of [decisions], drawn at random with [gameSeed], in their order.
List<(GameState, List<Action>)> _pick(
  List<(GameState, List<Action>)> decisions,
  int gameSeed,
) {
  final picked = ([
    for (var i = 0; i < decisions.length; i++) i,
  ]..shuffle(Random(gameSeed))).take(8).toList()..sort();
  return [for (final i in picked) decisions[i]];
}

/// The first game seed kept for evaluation.
const _evaluationStart = 9000000;

/// Throws an [ArgumentError] naming [gameSeed] if it is kept for evaluation
/// (9,000,000 or more), so no training game uses it.
void checkTrainingSeed(int gameSeed) {
  if (gameSeed >= _evaluationStart) {
    throw ArgumentError(
      'game seed $gameSeed is kept for evaluation; '
      'training game seeds must stay below $_evaluationStart',
    );
  }
}

/// Whether [legal] has a knock, a gin or a big gin.
bool offersKnockOrGin(List<Action> legal) =>
    legal.any((a) => a is Knock || a is Gin || a is BigGin);

/// Up to [count] of [candidates], in their order: without a position whose
/// view equals an earlier one, and with at most `count - (count / 5).ceil()`
/// that offer no knock or gin, so that at least a fifth do.
List<(GameState, List<Action>)> selectTraining(
  Iterable<(GameState, List<Action>)> candidates,
  int count,
) {
  final plainMax = count - (count / 5).ceil();
  final seen = <String>{};
  final kept = <(GameState, List<Action>)>[];
  var plain = 0;
  for (final candidate in candidates) {
    if (kept.length >= count) break;
    if (!seen.add(_viewKey(viewFor(candidate.$1, candidate.$1.turn)))) {
      continue;
    }
    if (!offersKnockOrGin(candidate.$2)) {
      if (plain >= plainMax) continue;
      plain++;
    }
    kept.add(candidate);
  }
  return kept;
}

String _viewKey(PlayerView v) => jsonEncode([
  v.seat,
  _cards(v.hand),
  _cards(v.discardPile),
  v.stockCount,
  [for (final m in v.history) '${m.seat} ${m.action.id}'],
  v.scores,
  v.phase.name,
  v.handNo,
  v.takenThisTurn?.toString(),
]);

List<String> _cards(List<Card> cards) => [for (final c in cards) '$c'];
