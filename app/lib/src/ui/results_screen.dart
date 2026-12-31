import 'dart:async';

import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart';

import '../game/decision_log_store.dart';
import '../game/game_store.dart';
import '../game/hand_reviewer.dart';
import '../models/model_catalog.dart';
import '../results/results_model.dart';
import 'game_review_screen.dart';
import 'replay_screen.dart';
import 'screen_header.dart';
import 'theme.dart';

/// Win rates, speed and legal moves per pair of players, from the decision
/// log; the finished games to replay and, those of the player, to review; and
/// `Export log`.
class ResultsScreen extends StatefulWidget {
  const ResultsScreen({
    super.key,
    required this.games,
    required this.log,
    required this.catalog,
    this.reviewer,
  });

  final GameStore games;
  final DecisionLogStore log;

  /// Names the players; an id no longer in it is shown as is.
  final ModelCatalog catalog;

  /// Has the reviews of the player's games, or makes them; null offers none.
  final HandReviewer? reviewer;

  @override
  State<ResultsScreen> createState() => _ResultsScreenState();
}

class _ResultsScreenState extends State<ResultsScreen> {
  late final _loaded = _load();
  bool _vsYou = true;

  Future<({ResultsTab vsYou, ResultsTab roundRobin})> _load() async =>
      resultTabs(await widget.log.records(), await widget.games.finished());

  Future<void> _export() async {
    final exported = await widget.log.export();
    if (exported || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('There is no log to export yet')),
    );
  }

  void _replay(FinishedGame f) {
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ReplayScreen(
            game: f.game,
            decisions: f.decisions,
            catalog: widget.catalog,
            reviewer: widget.reviewer,
          ),
        ),
      ),
    );
  }

  void _review(FinishedGame f, HandReviewer reviewer) {
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => GameReviewScreen(
            game: f.game,
            decisions: f.decisions,
            catalog: widget.catalog,
            reviewer: reviewer,
            games: widget.games,
          ),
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
                    final tab = _vsYou ? tabs.vsYou : tabs.roundRobin;
                    if (tab.isEmpty) {
                      return const _Note('No finished games yet');
                    }
                    return _TabBody(
                      key: ValueKey(_vsYou),
                      tab: tab,
                      vsYou: _vsYou,
                      label: widget.catalog.label,
                      onReplay: _replay,
                      onReview: switch (widget.reviewer) {
                        // Only the player's own games are reviewed.
                        final reviewer? when _vsYou => (f) => _review(
                          f,
                          reviewer,
                        ),
                        _ => null,
                      },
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
  const _TabBody({
    super.key,
    required this.tab,
    required this.vsYou,
    required this.label,
    required this.onReplay,
    required this.onReview,
  });

  final ResultsTab tab;
  final bool vsYou;
  final String Function(String name) label;
  final ValueChanged<FinishedGame> onReplay;

  /// Null when the games have no review.
  final ValueChanged<FinishedGame>? onReview;

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      slivers: [
        if (tab.pairs.isNotEmpty)
          SliverList.list(
            children: [
              Text(
                vsYou
                    ? 'Win rate against you, 95% interval'
                    : 'Win rate of the first player, 95% interval',
                style: const TextStyle(fontSize: 13, color: AppColors.muted),
              ),
              const SizedBox(height: 12),
              for (final p in tab.pairs) ...[
                _PairCard(pair: p, vsYou: vsYou, label: label),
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
                label: label,
                onTap: () => onReplay(tab.finished[i]),
                onReview: switch (onReview) {
                  final review? => () => review(tab.finished[i]),
                  null => null,
                },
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
  const _PairCard({
    required this.pair,
    required this.vsYou,
    required this.label,
  });

  final PairResult pair;
  final bool vsYou;
  final String Function(String name) label;

  @override
  Widget build(BuildContext context) {
    final PairResult(:a, :b, :games) = pair;
    final rated = vsYou && a.isHuman ? b : a;
    final (:lo, :hi) = rated.ci;
    final rate = rated.wins / games;
    final colour = rated.isModel ? AppColors.teal : AppColors.amber;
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
                  vsYou
                      ? label(rated.name)
                      : '${label(a.name)} vs ${label(b.name)}',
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
          for (final side in [a, b])
            if (side.isModel) ...[
              if (side.settings case final settings?)
                Text('${_prefix(side)}$settings', style: small),
              Text('${_prefix(side)}${_moves(side.moves)}', style: small),
            ],
          Text('$games ${games == 1 ? 'game' : 'games'}', style: small),
        ],
      ),
    );
  }

  /// Says whose line it is where both sides may have some.
  String _prefix(PairSide side) => vsYou ? '' : '${label(side.name)}: ';

  static String _moves(MoveStats m) =>
      '${m.meanSeconds.toStringAsFixed(1)} s/move · '
      'p95 ${m.p95Seconds.toStringAsFixed(1)} s · '
      '${_percent(1 - m.illegalRate)} legal · '
      '${_percent(m.fallbackRate)} fallback';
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

  final ResultsTab tab;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final (i, (value, caption)) in [
          ('${tab.games}', 'games played'),
          (
            tab.moves.moves == 0 ? '–' : _percent(1 - tab.moves.illegalRate),
            'legal moves',
          ),
          ('${tab.moves.fallbacks}', 'fallbacks'),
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
  const _GameRow({
    required this.finished,
    required this.label,
    required this.onTap,
    required this.onReview,
  });

  final FinishedGame finished;
  final String Function(String name) label;
  final VoidCallback onTap;
  final VoidCallback? onReview;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    final title = finished.title(label);
    final detail = finished.detail(label);
    final replay = Semantics(
      label: 'Replay $title, $detail',
      button: true,
      excludeSemantics: true,
      onTap: onTap,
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
                      title,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text,
                      ),
                    ),
                    Text(
                      detail,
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
    );
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: const BorderSide(color: AppColors.border),
      ),
      child: onReview == null
          ? replay
          : Row(
              children: [
                Expanded(child: replay),
                Semantics(
                  label: 'Review of the game $title, $detail',
                  button: true,
                  excludeSemantics: true,
                  onTap: onReview,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(44, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: onReview,
                    child: const Text('Review'),
                  ),
                ),
                const SizedBox(width: 10),
              ],
            ),
    );
  }
}
