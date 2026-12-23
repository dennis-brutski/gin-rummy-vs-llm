import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';

import '../game/game_store.dart';
import '../models/participant.dart';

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

/// Every finished game between two sides; [a] and [b] are sorted by name, then
/// by settings.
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
    this.settings,
    required this.isHuman,
    required this.isModel,
    required this.wins,
    required this.ci,
    required this.moves,
  });

  final String name;

  /// How the model was asked, ready to show: its answer mode and prompt
  /// version, or `Mixed settings`. Null for a side without logged settings.
  final String? settings;
  final bool isHuman;

  /// Whether its moves are logged: neither the human nor a bot.
  final bool isModel;
  final int wins;

  /// The 95% Wilson interval of its win rate.
  final ({double lo, double hi}) ci;

  /// Its logged decisions; none for the human and the bots.
  final MoveStats moves;
}

/// A finished game with its record in the log (null for one played before
/// games were logged) and its logged decisions.
class FinishedGame {
  const FinishedGame(this.game, this.logged, this.decisions);

  final SavedGame game;
  final LoggedGame? logged;
  final List<LoggedDecision> decisions;

  /// Who played, each named by [label].
  String title(String Function(String name) label) =>
      game.players.map(label).join(' vs ');

  /// Who won and how, the winner named by [label]; or the number of moves.
  String detail(String Function(String name) label) {
    if (logged case LoggedGame(
      :final winner?,
      finalScores: [_, _] && final scores,
      :final hands?,
    )) {
      return '${label(game.players[winner])} won '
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
        if (g.playerTypes.contains(PlayerType.human) == vsYou) g.gameId: g,
    };
    final counted = [for (final id in games.keys) ...?decisions[id]];
    return ResultsTab(
      pairs: summarize([...games.values, ...counted]),
      games: games.length,
      moves: MoveStats(counted.map((d) => d.outcome)),
      finished: [
        for (final g in finished.reversed)
          if (g.players.contains(Participant.human.id) == vsYou)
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

/// One [PairResult] per pair of sides in the decision log's [records], in
/// order of first appearance: a player asked with other settings is another
/// side. Only finished games (those with a [LoggedGame]) count, with their
/// decisions.
List<PairResult> summarize(Iterable<LogRecord> records) {
  final decisions = _decisionsByGame(records);
  final pairs = <(_SideKey, _SideKey), (_Side, _Side)>{};
  for (final game in records.whereType<LoggedGame>()) {
    final moves = [
      for (final seat in const [0, 1])
        [
          for (final d in decisions[game.gameId] ?? const <LoggedDecision>[])
            if (d.seat == seat) d,
        ],
    ];
    final keys = [
      for (final seat in const [0, 1])
        (name: game.players[seat], settings: _settingsOf(moves[seat])),
    ];
    // The seat of the side that sorts first.
    final seatA = _compare(keys[0], keys[1]) <= 0 ? 0 : 1;
    final seatB = 1 - seatA;
    final (a, b) = pairs.putIfAbsent((
      keys[seatA],
      keys[seatB],
    ), () => (_Side(), _Side()));
    a.add(game, seatA, moves[seatA]);
    b.add(game, seatB, moves[seatB]);
  }

  return [
    for (final MapEntry(key: (keyA, keyB), value: (a, b)) in pairs.entries)
      PairResult(a: a.result(keyA), b: b.result(keyB), games: a.games),
  ];
}

/// What keeps one side apart from another; see [PairSide.settings].
typedef _SideKey = ({String name, String? settings});

int _compare(_SideKey a, _SideKey b) {
  final byName = a.name.compareTo(b.name);
  return byName != 0 ? byName : (a.settings ?? '').compareTo(b.settings ?? '');
}

/// The [PairSide.settings] of one seat's [decisions] in one game. Decisions
/// without a mode say nothing about them.
String? _settingsOf(List<LoggedDecision> decisions) {
  final settings = {
    for (final LoggedDecision(:mode, :promptVersion) in decisions)
      if (mode != null)
        [
          _modeName(mode),
          if (promptVersion != null) 'prompt $promptVersion',
        ].join(' · '),
  };
  return settings.length > 1 ? 'Mixed settings' : settings.firstOrNull;
}

/// What screens call the answer mode logged as [wire]; [wire] itself for one
/// this version does not know.
String _modeName(String wire) {
  for (final mode in AnswerMode.values) {
    if (mode.wire != wire) continue;
    return switch (mode) {
      AnswerMode.jsonReason => 'With reason',
      AnswerMode.jsonAction => 'Action only',
      AnswerMode.score => 'Score',
    };
  }
  return wire;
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
    if (type == PlayerType.human) isHuman = true;
    if (type != null && type != PlayerType.human && type != PlayerType.bot) {
      isModel = true;
    }
    outcomes.addAll(decisions.map((d) => d.outcome));
  }

  PairSide result(_SideKey key) => PairSide(
    name: key.name,
    settings: key.settings,
    isHuman: isHuman,
    isModel: isModel,
    wins: wins,
    ci: wilson(wins, games),
    moves: MoveStats(outcomes),
  );
}
