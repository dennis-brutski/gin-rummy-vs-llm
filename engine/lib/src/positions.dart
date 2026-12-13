import 'dart:convert';
import 'dart:math';

import 'actions.dart';
import 'bots/careful_player.dart';
import 'bots/greedy_player.dart';
import 'bots/teacher_player.dart';
import 'card.dart';
import 'game.dart';
import 'match.dart';
import 'view.dart';

/// One position as a line of JSON: a random decision, with at least two legal
/// actions, of the Greedy against Careful game with [gameSeed]. Careful has
/// seat 0 in games with an odd seed.
///
/// Cards are text, actions ids, and piles have their top last. `greedy` is the
/// action Greedy picks there. With [teacherDeals], `teacher` is the action the
/// Teacher picks with that many deals, and `values` and `std_errors` are its
/// numbers for every legal action.
Future<String> positionLine(int gameSeed, {int? teacherDeals}) async {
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
  final view = viewFor(s, s.turn);
  final greedy = await GreedyPlayer().decide(view, legal);
  final teacher = teacherDeals == null
      ? null
      : await TeacherPlayer(
          seed: gameSeed,
          deals: teacherDeals,
        ).decide(view, legal);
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
    if (teacher != null) ...{
      'teacher': teacher.action.id,
      'values': teacher.meta['values'],
      'std_errors': teacher.meta['std_errors'],
    },
  });
}

List<String> _cards(List<Card> cards) => [for (final c in cards) '$c'];
