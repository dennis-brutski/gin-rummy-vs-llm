import 'dart:convert';

import 'move_stats.dart';

/// A record of the decision log that `DecisionLog` writes.
///
/// Decisions join to their game by [gameId] and seat, never by model name:
/// the app's game lines hold catalog ids, its decision lines file names.
sealed class LogRecord {
  const LogRecord({required this.gameId});

  final String gameId;
}

/// A `decision` line. Fields missing from the line are null.
///
/// It joins to its [LoggedGame] by [gameId] and [seat], never by [model]: the
/// app's game lines hold catalog ids, its decision lines file names.
final class LoggedDecision extends LogRecord {
  const LoggedDecision({
    required super.gameId,
    required this.seat,
    this.handNo,
    this.turn,
    this.model,
    this.mode,
    this.promptVersion,
    this.reason,
    this.outcome = const DecisionOutcome(),
  });

  final int seat;
  final int? handNo;

  /// How many moves were made in the hand before this one.
  final int? turn;
  final String? model;
  final String? mode;
  final String? promptVersion;
  final String? reason;
  final DecisionOutcome outcome;
}

/// A `game` line, written when a game is over. Fields missing from the line
/// are null or empty.
final class LoggedGame extends LogRecord {
  const LoggedGame({
    required super.gameId,
    required this.players,
    this.playerTypes = const [],
    this.networks = const [],
    this.winner,
    this.finalScores = const [],
    this.hands,
  });

  /// The two players' names, by seat.
  final List<String> players;

  /// By seat, e.g. `local_llm`, `bot`, `human`.
  final List<String> playerTypes;

  /// By seat, the name of a bot's network; null for a human or a model.
  final List<String?> networks;

  /// The winner's seat.
  final int? winner;

  /// By seat.
  final List<int> finalScores;
  final int? hands;
}

/// The games and decisions in the [lines] of a decision log, in their order.
///
/// A line that is damaged, or that lacks what identifies it (game id and seat
/// of a decision, game id and two players of a game), is skipped. Of several
/// decisions with the same game id, hand number and turn only the last
/// counts: a move made just before the app is killed is made, and logged,
/// again. The same holds for several lines of one game.
Future<List<LogRecord>> parseDecisionLog(Stream<String> lines) async {
  // Holds the typed records only: the lines are bulky.
  final records = <Object, LogRecord>{};
  await for (final line in lines) {
    final record = _parseLine(line);
    if (record == null) continue;
    final key = switch (record) {
      LoggedGame() => record.gameId,
      LoggedDecision(:final gameId, :final handNo?, :final turn?) => (
        gameId,
        handNo,
        turn,
      ),
      // Nothing tells which move it is, so it repeats none.
      LoggedDecision() => Object(),
    };
    // Removed first, so that the record takes the place of its last line.
    records
      ..remove(key)
      ..[key] = record;
  }
  return records.values.toList();
}

LogRecord? _parseLine(String line) {
  final Object? json;
  try {
    json = jsonDecode(line);
  } on FormatException {
    // A line cut off by a crash, or empty.
    return null;
  }
  return switch (json) {
    {
      'type': 'decision',
      'game_id': final String gameId,
      'seat': final int seat,
    } =>
      LoggedDecision(
        gameId: gameId,
        seat: seat,
        handNo: _as(json['hand_no']),
        turn: _as(json['turn']),
        model: _as(json['model']),
        mode: _as(json['mode']),
        promptVersion: _as(json['prompt_version']),
        reason: _as(json['reason']),
        outcome: DecisionOutcome.fromFields(json.cast()),
      ),
    {
      'type': 'game',
      'game_id': final String gameId,
      'players': [final String p0, final String p1],
    } =>
      LoggedGame(
        gameId: gameId,
        players: [p0, p1],
        playerTypes: _list(json['player_types']),
        networks: _list(json['networks']),
        winner: _as(json['winner']),
        finalScores: _list(json['final_scores']),
        hands: _as(json['hands']),
      ),
    _ => null,
  };
}

/// [value], or null when it is not a [T].
T? _as<T extends Object>(Object? value) => value is T ? value : null;

/// [value], or an empty list when it is not a list of [T] only: these lists
/// are by seat, so leaving out single items would shift the rest.
List<T> _list<T>(Object? value) =>
    value is List && value.every((x) => x is T) ? value.cast<T>() : const [];
