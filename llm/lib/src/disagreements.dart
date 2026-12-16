import 'package:gin_engine/gin_engine.dart';

import 'client.dart';
import 'llm_player.dart';
import 'move_stats.dart';
import 'prompt.dart';

/// A position of model A's decision log and the move A played there.
final class LoggedPosition {
  const LoggedPosition(this.state, this.legal, this.played, this.line);

  final GameState state;
  final List<Action> legal;

  /// A's action id.
  final String played;

  /// The position line, as `positionJson` writes it.
  final String line;
}

/// The positions of match.dart decision logs that model B is to score, in
/// input order: `type: decision` records only, positions with at least two
/// legal actions, and no two with the same line.
final class DecisionPositions {
  /// The `type: decision` records read.
  int read = 0;

  /// Positions skipped for having one legal action.
  int single = 0;

  /// Positions dropped for equalling an earlier one.
  int duplicates = 0;

  final List<LoggedPosition> positions = [];
  final Set<String> _seen = {};

  /// Adds [record] if it is a `type: decision` record and its position is
  /// kept; skips other records.
  ///
  /// Throws what `positionOfDecision` throws (an [ArgumentError] for an
  /// evaluation seed, a [FormatException] for a missing field or a `legal`
  /// that differs), and a [FormatException] if `action` is missing or not
  /// among the legal actions.
  void add(Map<String, Object?> record) {
    if (record['type'] != 'decision') return;
    read++;
    final (s, legal) = positionOfDecision(record);
    final played = record['action'];
    if (played is! String) {
      throw const FormatException('missing field "action"');
    }
    if (!legal.any((a) => a.id == played)) {
      throw FormatException('action "$played" is not a legal action');
    }
    if (legal.length < 2) {
      single++;
      return;
    }
    final line = positionJson(s, legal);
    if (!_seen.add(line)) {
      duplicates++;
      return;
    }
    positions.add(LoggedPosition(s, legal, played, line));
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
