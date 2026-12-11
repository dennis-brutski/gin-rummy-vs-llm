import 'dart:async';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart' show wilson;
import 'package:material_ui/material_ui.dart';

import '../device/device_services.dart';
import '../game/decision_log_file.dart';
import '../game/game_store.dart';
import '../models/model_catalog.dart';
import '../results/results_model.dart';
import 'replay_screen.dart';
import 'screen_header.dart';
import 'theme.dart';

/// Win rates, speed and legal moves per pair of players, from the decision
/// log; the finished games to replay; and `Export log`.
class ResultsScreen extends StatefulWidget {
  const ResultsScreen({super.key, required this.games, required this.device});

  final GameStore games;
  final DeviceServices device;

  @override
  State<ResultsScreen> createState() => _ResultsScreenState();
}

typedef _Line = Map<String, Object?>;

class _ResultsScreenState extends State<ResultsScreen> {
  late final Future<(_Tab, _Tab)> _loaded = _load();
  bool _vsYou = true;

  /// The `vs you` and the `Round robin` tab.
  Future<(_Tab, _Tab)> _load() async {
    final lines = await readDecisionLog(await widget.device.documents());
    final finished = await widget.games.finished();
    return (
      _Tab(lines, finished, vsYou: true),
      _Tab(lines, finished, vsYou: false),
    );
  }

  Future<void> _export() async {
    final docs = await widget.device.documents();
    final log = File('${docs.path}/$decisionLogName');
    if (log.existsSync()) {
      await widget.device.share(log);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('There is no log to export yet')),
      );
    }
  }

  void _replay(_Finished f) {
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ReplayScreen(game: f.game, decisions: f.decisions),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ScreenHeader('Results'),
              const SizedBox(height: 16),
              _Tabs(
                vsYou: _vsYou,
                onChanged: (vsYou) => setState(() => _vsYou = vsYou),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: FutureBuilder(
                  future: _loaded,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return _Note(
                        'Could not read the results: ${snapshot.error}',
                      );
                    }
                    final tabs = snapshot.data;
                    if (tabs == null) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final tab = _vsYou ? tabs.$1 : tabs.$2;
                    if (tab.isEmpty) {
                      return const _Note('No finished games yet');
                    }
                    return _TabBody(
                      key: ValueKey(_vsYou),
                      tab: tab,
                      onReplay: _replay,
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              Semantics(
                label: 'Export log',
                button: true,
                excludeSemantics: true,
                child: OutlinedButton.icon(
                  onPressed: () => unawaited(_export()),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: AppColors.surface,
                    minimumSize: const Size(44, 52),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  icon: const Icon(Icons.ios_share_rounded, size: 18),
                  label: const Text(
                    'Export log',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A finished game with its `game` line (null for one played before games
/// were logged) and its `decision` lines.
class _Finished {
  _Finished(this.game, this.line, this.decisions);

  final SavedGame game;
  final _Line? line;
  final List<_Line> decisions;

  String get title => game.players.map(playerLabel).join(' vs ');

  String get detail {
    if (line case {
      'winner': final int winner,
      'final_scores': final List<Object?> scores,
      'hands': final int hands,
    }) {
      return '${playerLabel(game.players[winner])} won '
          '${scores[winner]}–${scores[1 - winner]} · '
          '$hands ${hands == 1 ? 'hand' : 'hands'}';
    }
    return '${game.actions.length} moves';
  }
}

/// What one tab shows: the games you played, or those you watched.
class _Tab {
  factory _Tab(
    List<_Line> lines,
    List<SavedGame> finished, {
    required bool vsYou,
  }) {
    final games = <Object?, _Line>{
      for (final l in lines)
        if (l['type'] == 'game' && _types(l).contains('human') == vsYou)
          l['game_id']: l,
    };
    final decisions = <Object?, List<_Line>>{};
    for (final l in lines) {
      if (l['type'] == 'decision') {
        decisions.putIfAbsent(l['game_id'], () => []).add(l);
      }
    }
    final counted = [for (final id in games.keys) ...?decisions[id]];
    return _Tab._(
      vsYou: vsYou,
      pairs: summarize([...games.values, ...counted]),
      models: {
        for (final g in games.values)
          for (final (seat, type) in _types(g).indexed)
            if (type != 'human' && type != 'bot') (g['players'] as List)[seat],
      },
      humans: {
        for (final g in games.values)
          for (final (seat, type) in _types(g).indexed)
            if (type == 'human') (g['players'] as List)[seat],
      },
      games: games.length,
      moves: counted.length,
      illegal: counted.where((d) => d['valid'] == false).length,
      fallbacks: counted.where((d) => d['fallback'] == true).length,
      finished: [
        // The latest first.
        for (final g in finished.reversed)
          if (g.players.contains('human') == vsYou)
            _Finished(
              g,
              games['${g.seed}'],
              decisions['${g.seed}'] ?? const [],
            ),
      ],
    );
  }

  _Tab._({
    required this.vsYou,
    required this.pairs,
    required this.models,
    required this.humans,
    required this.games,
    required this.moves,
    required this.illegal,
    required this.fallbacks,
    required this.finished,
  });

  static List<Object?> _types(_Line game) =>
      game['player_types'] as List<Object?>? ?? const [];

  final bool vsYou;
  final List<PairResult> pairs;

  /// The players whose moves are logged.
  final Set<Object?> models;
  final Set<Object?> humans;
  final int games;
  final int moves;
  final int illegal;
  final int fallbacks;
  final List<_Finished> finished;

  bool get isEmpty => pairs.isEmpty && finished.isEmpty;
}

/// `vs you` and `Round robin`.
class _Tabs extends StatelessWidget {
  const _Tabs({required this.vsYou, required this.onChanged});

  final bool vsYou;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 46,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (label, value) in const [
            ('vs you', true),
            ('Round robin', false),
          ])
            Expanded(
              child: Semantics(
                label: label,
                button: true,
                selected: vsYou == value,
                excludeSemantics: true,
                child: Material(
                  color: vsYou == value ? AppColors.border : AppColors.surface,
                  child: InkWell(
                    onTap: () => onChanged(value),
                    child: Center(
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: vsYou == value
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: vsYou == value
                              ? AppColors.text
                              : AppColors.muted,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 15, color: AppColors.muted),
    ),
  );
}

class _TabBody extends StatelessWidget {
  const _TabBody({super.key, required this.tab, required this.onReplay});

  final _Tab tab;
  final ValueChanged<_Finished> onReplay;

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      slivers: [
        if (tab.pairs.isNotEmpty)
          SliverList.list(
            children: [
              Text(
                tab.vsYou
                    ? 'Win rate against you, 95% interval'
                    : 'Win rate of the first player, 95% interval',
                style: const TextStyle(fontSize: 13, color: AppColors.muted),
              ),
              const SizedBox(height: 12),
              for (final p in tab.pairs) ...[
                _PairCard(pair: p, tab: tab),
                const SizedBox(height: 12),
              ],
              _Totals(tab),
              const SizedBox(height: 16),
            ],
          ),
        if (tab.finished.isNotEmpty) ...[
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                'Replay games move by move',
                style: TextStyle(
                  fontFamily: 'Space Grotesk',
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text,
                ),
              ),
            ),
          ),
          SliverList.builder(
            itemCount: tab.finished.length,
            itemBuilder: (_, i) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _GameRow(
                finished: tab.finished[i],
                onTap: () => onReplay(tab.finished[i]),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// `66.7%`, or `100%` for a whole number.
String _percent(double x) {
  final text = (x * 100).toStringAsFixed(1);
  return '${text.endsWith('.0') ? text.substring(0, text.length - 2) : text}%';
}

/// A pair's win rate with its bar and interval, and how its models moved. On
/// `vs you` the rate is your opponent's, otherwise the first player's.
class _PairCard extends StatelessWidget {
  const _PairCard({required this.pair, required this.tab});

  final PairResult pair;
  final _Tab tab;

  @override
  Widget build(BuildContext context) {
    final p = pair;
    final ofB = tab.vsYou && tab.humans.contains(p.a);
    final rated = ofB ? p.b : p.a;
    final wins = ofB ? p.winsB : p.winsA;
    final (lo, hi) = ofB ? _interval(p.winsB, p.games) : p.ciA;
    final rate = wins / p.games;
    final colour = tab.models.contains(rated)
        ? AppColors.teal
        : AppColors.amber;
    final a = playerLabel(p.a);
    final b = playerLabel(p.b);
    final moves = [
      if (tab.models.contains(p.a))
        (a, _moves(p.meanSecA, p.p95SecA, p.illegalRateA, p.fallbackRateA)),
      if (tab.models.contains(p.b))
        (b, _moves(p.meanSecB, p.p95SecB, p.illegalRateB, p.fallbackRateB)),
    ];
    const small = TextStyle(fontSize: 12, color: AppColors.muted);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tab.vsYou ? playerLabel(rated) : '$a vs $b',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppColors.text,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                _percent(rate),
                style: TextStyle(
                  fontFamily: 'Space Grotesk',
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: colour,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Semantics(
            container: true,
            label:
                'Win rate ${_percent(rate)}, 95% interval '
                '${_percent(lo)} to ${_percent(hi)}',
            child: _WinBar(rate: rate, lo: lo, hi: hi, colour: colour),
          ),
          const SizedBox(height: 8),
          for (final (name, text) in moves)
            Text(tab.vsYou ? text : '$name: $text', style: small),
          Text('${p.games} ${p.games == 1 ? 'game' : 'games'}', style: small),
        ],
      ),
    );
  }

  static String _moves(double mean, double p95, double bad, double fallback) =>
      '${mean.toStringAsFixed(1)} s/move · p95 ${p95.toStringAsFixed(1)} s · '
      '${_percent(1 - bad)} legal · ${_percent(fallback)} fallback';

  static (double, double) _interval(int wins, int games) {
    final ci = wilson(wins, games);
    return (ci.lo, ci.hi);
  }
}

/// The win rate as a bar, with the interval's ends marked across it.
class _WinBar extends StatelessWidget {
  const _WinBar({
    required this.rate,
    required this.lo,
    required this.hi,
    required this.colour,
  });

  final double rate;
  final double lo;
  final double hi;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    final edge = BorderSide(
      color: AppColors.text.withValues(alpha: 0.7),
      width: 2,
    );
    return SizedBox(
      height: 16,
      child: LayoutBuilder(
        builder: (context, box) => Stack(
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: 3,
              height: 10,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(5),
                ),
              ),
            ),
            Positioned(
              left: 0,
              width: box.maxWidth * rate,
              top: 3,
              height: 10,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colour,
                  borderRadius: BorderRadius.circular(5),
                ),
              ),
            ),
            Positioned(
              left: box.maxWidth * lo,
              width: box.maxWidth * (hi - lo),
              top: 0,
              height: 16,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(left: edge, right: edge),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Games played, legal moves and fallbacks over the whole tab.
class _Totals extends StatelessWidget {
  const _Totals(this.tab);

  final _Tab tab;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final (i, (value, caption)) in [
          ('${tab.games}', 'games played'),
          (
            tab.moves == 0 ? '–' : _percent(1 - tab.illegal / tab.moves),
            'legal moves',
          ),
          ('${tab.fallbacks}', 'fallbacks'),
        ].indexed) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      value,
                      style: const TextStyle(
                        fontFamily: 'Space Grotesk',
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: AppColors.text,
                      ),
                    ),
                  ),
                  Text(
                    caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _GameRow extends StatelessWidget {
  const _GameRow({required this.finished, required this.onTap});

  final _Finished finished;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    return Semantics(
      label: 'Replay ${finished.title}, ${finished.detail}',
      button: true,
      excludeSemantics: true,
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: const BorderSide(color: AppColors.border),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                const Icon(
                  Icons.replay_rounded,
                  size: 18,
                  color: AppColors.muted,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        finished.title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.text,
                        ),
                      ),
                      Text(
                        finished.detail,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
