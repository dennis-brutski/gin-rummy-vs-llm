import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';

import '../game/game_store.dart';
import '../models/model_catalog.dart';

/// What one tab of Results shows: the games you played, or those you watched.
class ResultsTab {
  const ResultsTab({
    required this.pairs,
    required this.games,
    required this.moves,
    required this.finished,
  });

  final List<PairResult> pairs;

  /// How many games [pairs] cover together.
  final int games;

  /// All logged moves of these games.
  final MoveStats moves;

  /// The games to replay, the latest first.
  final List<FinishedGame> finished;

  bool get isEmpty => pairs.isEmpty && finished.isEmpty;
}

/// Every finished game between two sides; [a] and [b] are sorted by name.
class PairResult {
  const PairResult({required this.a, required this.b, required this.games});

  final PairSide a;
  final PairSide b;
  final int games;
}

/// One side of a pair over all the pair's games.
class PairSide {
  const PairSide({
    required this.name,
    required this.isHuman,
    required this.isModel,
    required this.wins,
    required this.ci,
    required this.moves,
  });

  final String name;
  final bool isHuman;

  /// Whether its moves are logged: neither the human nor the Bot.
  final bool isModel;
  final int wins;

  /// The 95% Wilson interval of its win rate.
  final ({double lo, double hi}) ci;

  /// Its logged decisions; none for the human and the Bot.
  final MoveStats moves;
}

/// A finished game with its record in the log (null for one played before
/// games were logged) and its logged decisions.
class FinishedGame {
  const FinishedGame(this.game, this.logged, this.decisions);

  final SavedGame game;
  final LoggedGame? logged;
  final List<LoggedDecision> decisions;

  String get title => game.players.map(playerLabel).join(' vs ');

  String get detail {
    if (logged case LoggedGame(
      :final winner?,
      finalScores: [_, _] && final scores,
      :final hands?,
    )) {
      return '${playerLabel(game.players[winner])} won '
          '${scores[winner]}–${scores[1 - winner]} · '
          '$hands ${hands == 1 ? 'hand' : 'hands'}';
    }
    return '${game.actions.length} moves';
  }
}

/// The `vs you` and the `Round robin` tab, from the decision [log] and the
/// [finished] games, the latest last.
({ResultsTab vsYou, ResultsTab roundRobin}) resultTabs(
  List<LogRecord> log,
  List<SavedGame> finished,
) {
  final decisions = _decisionsByGame(log);
  ResultsTab tab({required bool vsYou}) {
    final games = {
      for (final g in log.whereType<LoggedGame>())
        if (g.playerTypes.contains('human') == vsYou) g.gameId: g,
    };
    final counted = [for (final id in games.keys) ...?decisions[id]];
    return ResultsTab(
      pairs: summarize([...games.values, ...counted]),
      games: games.length,
      moves: MoveStats(counted.map((d) => d.outcome)),
      finished: [
        for (final g in finished.reversed)
          if (g.players.contains('human') == vsYou)
            // A game is logged under its seed.
            FinishedGame(
              g,
              games['${g.seed}'],
              decisions['${g.seed}'] ?? const [],
            ),
      ],
    );
  }

  return (vsYou: tab(vsYou: true), roundRobin: tab(vsYou: false));
}

/// One [PairResult] per pair of players in the decision log's [records], in
/// order of first appearance. Only finished games (those with a [LoggedGame])
/// count, with their decisions.
List<PairResult> summarize(Iterable<LogRecord> records) {
  final decisions = _decisionsByGame(records);
  final pairs = <(String, String), (_Side, _Side)>{};
  for (final game in records.whereType<LoggedGame>()) {
    final [p0, p1] = game.players;
    // The seat of the side whose name sorts first.
    final seatA = p0.compareTo(p1) <= 0 ? 0 : 1;
    final (a, b) = pairs.putIfAbsent((
      game.players[seatA],
      game.players[1 - seatA],
    ), () => (_Side(), _Side()));
    for (final (side, seat) in [(a, seatA), (b, 1 - seatA)]) {
      side.add(game, seat, [
        for (final d in decisions[game.gameId] ?? const <LoggedDecision>[])
          if (d.seat == seat) d,
      ]);
    }
  }

  return [
    for (final MapEntry(key: (nameA, nameB), value: (a, b)) in pairs.entries)
      PairResult(a: a.result(nameA), b: b.result(nameB), games: a.games),
  ];
}

Map<String, List<LoggedDecision>> _decisionsByGame(
  Iterable<LogRecord> records,
) {
  final decisions = <String, List<LoggedDecision>>{};
  for (final d in records.whereType<LoggedDecision>()) {
    decisions.putIfAbsent(d.gameId, () => []).add(d);
  }
  return decisions;
}

/// Adds up what one side of a pair did over its games.
class _Side {
  int games = 0;
  int wins = 0;
  bool isHuman = false;
  bool isModel = false;
  final outcomes = <DecisionOutcome>[];

  /// Counts [game], in which this side had [seat] and made [decisions].
  void add(LoggedGame game, int seat, List<LoggedDecision> decisions) {
    games++;
    if (game.winner == seat) wins++;
    final type = game.playerTypes.elementAtOrNull(seat);
    if (type == 'human') isHuman = true;
    if (type != null && type != 'human' && type != 'bot') isModel = true;
    outcomes.addAll(decisions.map((d) => d.outcome));
  }

  PairSide result(String name) => PairSide(
    name: name,
    isHuman: isHuman,
    isModel: isModel,
    wins: wins,
    ci: wilson(wins, games),
    moves: MoveStats(outcomes),
  );
}
