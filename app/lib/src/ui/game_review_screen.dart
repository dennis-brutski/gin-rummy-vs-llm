import 'dart:async';

import 'package:gin_engine/gin_engine.dart' show HandReview, Phase;
import 'package:gin_llm/gin_llm.dart' show LoggedDecision;
import 'package:material_ui/material_ui.dart';

import '../game/game_steps.dart';
import '../game/game_store.dart';
import '../game/hand_reviewer.dart';
import '../game/knock_habit.dart';
import '../models/model_catalog.dart';
import '../models/participant.dart';
import 'replay_screen.dart';
import 'review_panel.dart';
import 'screen_header.dart';
import 'theme.dart';

const _muted = TextStyle(fontSize: 13, color: AppColors.muted);
const _strong = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);
const _heading = TextStyle(
  fontFamily: 'Space Grotesk',
  fontSize: 15,
  fontWeight: FontWeight.w600,
);

/// A finished [game] of the player: who won, what decided it, a row per hand
/// that opens the replay, and a habit of the last games. Hands without a review
/// are reviewed now and show how far that is.
class GameReviewScreen extends StatefulWidget {
  const GameReviewScreen({
    super.key,
    required this.game,
    required this.decisions,
    required this.catalog,
    required this.reviewer,
    required this.games,
  });

  final SavedGame game;

  /// This game's decisions in the decision log, for the replay.
  final List<LoggedDecision> decisions;

  /// Names the players; an id no longer in it is shown as is.
  final ModelCatalog catalog;
  final HandReviewer reviewer;

  /// Has the finished games, for the habit.
  final GameStore games;

  @override
  State<GameReviewScreen> createState() => _GameReviewScreenState();
}

class _GameReviewScreenState extends State<GameReviewScreen> {
  late final _steps = replaySteps(widget.game.seed, widget.game.actions);
  late final _hands = [
    for (final hand in replayHands(_steps ?? const []))
      if (hand.result != null) hand,
  ];
  late final _names = [
    for (final id in widget.game.players)
      Participant.fromId(id, widget.catalog).label,
  ];

  /// The seeds of the player's finished games, the oldest first.
  List<int> _seeds = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadSeeds());
    // The reviewer tells its listeners, which a build does not allow.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.reviewer.addGame(widget.game);
    });
  }

  Future<void> _loadSeeds() async {
    final List<SavedGame> finished;
    try {
      finished = await widget.games.finished();
    } on Object catch (e) {
      debugPrint('Finished games not read: $e');
      return;
    }
    if (!mounted) return;
    setState(
      () => _seeds = [
        for (final g in finished)
          if (g.players.contains(Participant.human.id)) g.seed,
      ],
    );
  }

  void _replay(int step) => unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReplayScreen(
          game: widget.game,
          decisions: widget.decisions,
          catalog: widget.catalog,
          reviewer: widget.reviewer,
          startAt: step,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ScreenHeader('Review of the game'),
              const SizedBox(height: 12),
              Expanded(
                child: _steps == null
                    ? const Center(
                        child: Text(
                          'This game no longer replays',
                          style: TextStyle(color: AppColors.muted),
                        ),
                      )
                    : SingleChildScrollView(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: ListenableBuilder(
                          listenable: widget.reviewer,
                          builder: (context, _) => _review(),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _review() {
    final reviewer = widget.reviewer;
    final seed = widget.game.seed;
    final habit = knockHabit([for (final s in _seeds) reviewer.reviewsOf(s)]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _outcome(),
          style: const TextStyle(
            fontFamily: 'Space Grotesk',
            fontSize: 20,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 14),
        ReviewBox(
          child: _Sums([
            for (final hand in _hands) reviewer.reviewOf(seed, hand.number),
          ]),
        ),
        for (final hand in _hands) ...[
          const SizedBox(height: 8),
          _row(
            hand,
            reviewer.reviewOf(seed, hand.number),
            reviewer.progressOf(seed, hand.number),
          ),
        ],
        if (habit != null) ...[
          const SizedBox(height: 14),
          ReviewBox(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(switch (habit.timing) {
                  KnockTiming.late => 'You often knock too late',
                  KnockTiming.early => 'You often knock too early',
                }, style: _heading),
                const SizedBox(height: 4),
                Text(
                  '${habit.times} times in your last ${habit.games} games. '
                  'It cost you about ${wholePercent(habit.perGame)} per game.',
                  style: _muted,
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  /// `Level 1 bot won 240–35`.
  String _outcome() {
    final s = _steps!.last.state;
    final winner = s.lastHand?.winner;
    final scores = s.finalScores;
    if (s.phase != Phase.gameOver || winner == null || scores == null) {
      return 'Not finished';
    }
    return '${_names[winner]} won ${scores[winner]}–${scores[1 - winner]}';
  }

  Widget _row(ReplayHand hand, HandReview? review, double? progress) {
    final result = hand.result!;
    final winner = result.winner;
    final dearest = review?.costly.firstOrNull;
    return _HandRow(
      title: 'Hand ${hand.number}',
      outcome: winner == null
          ? 'Draw'
          : '${_names[winner]} won ${result.points}',
      review: review,
      progress: progress,
      onTap: () => _replay(hand.start + (dearest?.move ?? 0)),
    );
  }
}

/// What decided the game, over the hands that have a review; the others are
/// null in [reviews].
class _Sums extends StatelessWidget {
  const _Sums(this.reviews);

  final List<HandReview?> reviews;

  @override
  Widget build(BuildContext context) {
    final done = reviews.nonNulls.toList();
    double sum(double Function(HandReview r) part) =>
        done.fold(0, (sum, r) => sum + part(r));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('What decided it', style: _heading),
        if (done.length < reviews.length) ...[
          const SizedBox(height: 4),
          Text(
            '${done.length} of ${reviews.length} hands checked',
            style: _muted,
          ),
        ],
        if (done.isNotEmpty) ...[
          const SizedBox(height: 8),
          ReviewBars(
            cards: sum((r) => r.cards),
            moves: sum((r) => r.moves),
            rest: sum((r) => r.rest),
          ),
        ],
      ],
    );
  }
}

/// A hand: who won it, how the chance to win changed and what the player's
/// moves cost, or how far its [review] is.
class _HandRow extends StatelessWidget {
  const _HandRow({
    required this.title,
    required this.outcome,
    required this.review,
    required this.progress,
    required this.onTap,
  });

  final String title;
  final String outcome;
  final HandReview? review;

  /// 0 to 1; null when the hand does not wait for a review.
  final double? progress;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    final review = this.review;
    final progress = this.progress;
    final chances = review == null
        ? null
        : '${wholePercent(review.before)} → ${wholePercent(review.after)}';
    // Also below 3 points: every costly move has its number.
    final moves = review == null
        ? null
        : review.costly.isEmpty
        ? '–'
        : signedPercent(review.moves);
    return Semantics(
      label: [
        title,
        outcome,
        if (chances != null) 'chance to win $chances',
        if (review != null)
          review.costly.isEmpty ? 'no costly move' : 'your moves $moves',
        if (review == null && progress != null)
          'checking, ${wholePercent(progress)}',
      ].join(', '),
      button: true,
      excludeSemantics: true,
      onTap: onTap,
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
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: _strong),
                      Text(outcome, style: _muted),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: review == null
                      ? progress == null
                            ? const SizedBox()
                            : LinearProgressIndicator(
                                value: progress,
                                color: AppColors.amber,
                                backgroundColor: AppColors.border,
                              )
                      : Wrap(
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 12,
                          children: [
                            Text(chances!, style: _muted),
                            Text(moves!, style: _strong),
                          ],
                        ),
                ),
                const SizedBox(width: 4),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: AppColors.muted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
