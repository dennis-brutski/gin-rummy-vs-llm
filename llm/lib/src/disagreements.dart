import 'package:gin_engine/gin_engine.dart';

import 'client.dart';
import 'llm_player.dart';
import 'move_stats.dart';
import 'prompt.dart';

/// Collects the positions of match.dart decision logs that model B is to
/// score. Refuses, with a [FormatException], a record whose `action`, the move
/// model A played, is missing or not among the legal actions.
DecisionPositions loggedPositions() => DecisionPositions(check: _checkPlayed);

void _checkPlayed(Map<String, Object?> record, List<Action> legal) {
  final played = record['action'];
  if (played is! String) {
    throw const FormatException('missing field "action"');
  }
  if (!legal.any((a) => a.id == played)) {
    throw FormatException('action "$played" is not a legal action');
  }
}

/// The positions where model B plays another move than A, and the counts.
final class Disagreements {
  Disagreements(this.lines, this.byKind, this.stats);

  /// The position lines kept, in input order.
  final List<String> lines;

  /// The disagreements by kind, every kind present.
  final Map<DecisionKind, int> byKind;

  /// B's decisions: count, fallbacks and seconds.
  final MoveStats stats;

  int get scored => stats.moves;
  int get total => lines.length;
}

/// Asks model B, through [client] in score mode, for its move in each of
/// [positions], and keeps those where its move differs from A's. A fallback
/// by B counts as no disagreement.
Future<Disagreements> findDisagreements(
  List<LoggedPosition> positions,
  LlmClient client, {
  required bool withRules,
}) async {
  final lines = <String>[];
  final byKind = {for (final k in DecisionKind.values) k: 0};
  final outcomes = <DecisionOutcome>[];
  for (final p in positions) {
    final s = p.state;
    final b = LlmPlayer(
      client: client,
      mode: AnswerMode.score,
      gameSeed: s.seed,
      withRules: withRules,
    );
    final d = await b.decide(viewFor(s, s.turn), p.legal);
    final outcome = DecisionOutcome.of(d);
    outcomes.add(outcome);
    if (outcome.fallback || d.action.id == p.played) continue;
    lines.add(p.line);
    final kind = decisionKindOf(s.phase, p.legal);
    byKind[kind] = byKind[kind]! + 1;
  }
  return Disagreements(lines, byKind, MoveStats(outcomes));
}
