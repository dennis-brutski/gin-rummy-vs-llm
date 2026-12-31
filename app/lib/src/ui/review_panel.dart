import 'dart:math' as math;

import 'package:gin_engine/gin_engine.dart' show Card, CostlyMove, HandReview;
import 'package:material_ui/material_ui.dart' hide Card;

import '../game/action_text.dart';
import 'playing_card.dart';
import 'theme.dart';

/// [chance] from 0 to 1 in whole percent.
String wholePercent(double chance) => '${(chance * 100).round()}%';

/// [change] with its sign: `−2%`, `+6%`.
String signedPercent(double change) =>
    '${change < 0 ? '\u2212' : '+'}${wholePercent(change.abs())}';

/// A change of the chance to win: `−23%`, `+6%`, or `even` below 3 points,
/// where the estimate says no more.
String changeText(double change) =>
    _isEven(change) ? 'even' : signedPercent(change);

bool _isEven(double change) => change.abs() < 0.03;

const _muted = TextStyle(fontSize: 13, color: AppColors.muted);
const _strong = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);

/// What decided a hand, on its result: how the chance to win changed, by the
/// cards and by the player's moves, and the moves that cost the most. While
/// there is no [review], how far it is ([progress]); without either, nothing.
class ReviewPanel extends StatelessWidget {
  const ReviewPanel({
    super.key,
    this.review,
    this.progress,
    required this.lost,
    required this.onShow,
  });

  final HandReview? review;

  /// 0 to 1.
  final double? progress;

  /// Whether the player lost the hand.
  final bool lost;

  /// Shows a move in the replay.
  final ValueChanged<CostlyMove> onShow;

  @override
  Widget build(BuildContext context) {
    final review = this.review;
    final progress = this.progress;
    if (review == null && progress == null) return const SizedBox.shrink();
    return ReviewBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              const Text(
                'Review',
                style: TextStyle(
                  fontFamily: 'Space Grotesk',
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (review != null)
                Text(
                  'Chance to win ${wholePercent(review.before)} → '
                  '${wholePercent(review.after)}',
                  style: _muted,
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (review != null)
            ..._found(review)
          else ...[
            const Text('Checking your moves…', style: _muted),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: progress,
              color: AppColors.amber,
              backgroundColor: AppColors.border,
            ),
            const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }

  List<Widget> _found(HandReview review) {
    final HandReview(:cards, :moves, :rest, :costly) = review;
    final others = costly.skip(1).toList();
    return [
      ReviewBars(cards: cards, moves: moves, rest: rest),
      const _Line(),
      if (costly.isEmpty) ...[
        const Text('No costly move found', style: _strong),
        if (lost && cards <= -0.05) ...[
          const SizedBox(height: 2),
          const Text('You lost this hand to the cards.', style: _muted),
        ],
        const SizedBox(height: 4),
      ] else
        _Move(costly.first, onShow: onShow),
      if (others.isNotEmpty) ...[
        const _Line(below: 0),
        _Fold(
          title: others.length == 1
              ? '1 more move'
              : '${others.length} more moves',
          value: signedPercent(others.fold(0, (sum, m) => sum + m.change)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, move) in others.indexed) ...[
                if (i > 0) const _Line(),
                _Move(move, onShow: onShow),
              ],
            ],
          ),
        ),
      ],
    ];
  }
}

extension on CostlyMove {
  /// How it changed the chance to win, below 0.
  double get change => chancePlayed - chanceBetter;
}

/// A bar each for what the cards, the player's moves and, from 5 points on,
/// the rest changed: to the left of the middle for a loss, to the right for a
/// gain.
class ReviewBars extends StatelessWidget {
  const ReviewBars({
    super.key,
    required this.cards,
    required this.moves,
    required this.rest,
  });

  final double cards;
  final double moves;
  final double rest;

  @override
  Widget build(BuildContext context) {
    final bars = [
      ('The cards', cards, AppColors.muted),
      ('Your moves', moves, AppColors.amber),
      if (rest.abs() >= 0.05) ('The rest', rest, AppColors.teal),
    ];
    // A small change does not fill the bar only because it is the largest.
    final full = bars.fold(0.25, (most, b) => math.max(most, b.$2.abs()));
    return Semantics(
      container: true,
      label: [
        for (final (label, change, _) in bars) '$label ${changeText(change)}',
      ].join(', '),
      excludeSemantics: true,
      child: Column(
        children: [
          for (final (label, change, color) in bars)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(
                    flex: 6,
                    child: Text(label, style: const TextStyle(fontSize: 14)),
                  ),
                  Expanded(
                    flex: 10,
                    child: _Bar(
                      share: _isEven(change) ? 0 : change / full,
                      color: color,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 4,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(changeText(change), style: _strong),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// A bar from a middle line, over [share] of its side: to the left below 0.
class _Bar extends StatelessWidget {
  const _Bar({required this.share, required this.color});

  final double share;
  final Color color;

  @override
  Widget build(BuildContext context) {
    Widget side(double share, Alignment from) => Expanded(
      child: share <= 0
          ? const SizedBox()
          : FractionallySizedBox(
              alignment: from,
              widthFactor: share,
              heightFactor: 0.7,
              child: ColoredBox(color: color),
            ),
    );
    return SizedBox(
      height: 16,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          side(-share, Alignment.centerRight),
          const SizedBox(
            width: 1,
            child: ColoredBox(color: AppColors.looseLine),
          ),
          side(share, Alignment.centerLeft),
        ],
      ),
    );
  }
}

/// A costly move: its place in the hand, what it cost, what was better, and a
/// button that shows it.
class _Move extends StatelessWidget {
  const _Move(this.costly, {required this.onShow});

  final CostlyMove costly;
  final ValueChanged<CostlyMove> onShow;

  @override
  Widget build(BuildContext context) {
    final number = costly.move + 1;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Move $number',
                style: const TextStyle(fontSize: 12, color: AppColors.muted),
              ),
              Text.rich(
                TextSpan(
                  text: describePlayed(costly.played),
                  children: [
                    TextSpan(
                      text: ' ${signedPercent(costly.change)}',
                      style: const TextStyle(color: AppColors.amber),
                    ),
                  ],
                ),
                style: _strong,
              ),
              Text(
                'Better: ${describeBetter(costly.better)}',
                style: const TextStyle(fontSize: 14),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        OutlinedButton(
          onPressed: () => onShow(costly),
          child: Text('Show', semanticsLabel: 'Show move $number'),
        ),
      ],
    );
  }
}

/// The cards left in the stock when a hand ended, folded at first.
class StockLeft extends StatelessWidget {
  const StockLeft({super.key, required this.stock});

  /// As the game keeps it: the next card to be drawn is the last.
  final List<Card> stock;

  @override
  Widget build(BuildContext context) {
    return ReviewBox(
      vertical: 0,
      child: _Fold(
        title: 'Cards left in the stock',
        value: '${stock.length}',
        child: Wrap(
          spacing: 4,
          runSpacing: 6,
          children: [
            for (final card in stock.reversed)
              PlayingCard(card: card, width: 34),
          ],
        ),
      ),
    );
  }
}

/// The frame of a panel of a review.
class ReviewBox extends StatelessWidget {
  const ReviewBox({super.key, required this.child, this.vertical = 10});

  final Widget child;
  final double vertical;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 12, vertical: vertical),
        child: child,
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({this.below = 8});

  final double below;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: 8, bottom: below),
    child: const Divider(height: 1, thickness: 1, color: AppColors.border),
  );
}

/// A line with [title] and [value] that shows and hides [child] below it.
class _Fold extends StatefulWidget {
  const _Fold({required this.title, required this.value, required this.child});

  final String title;
  final String value;
  final Widget child;

  @override
  State<_Fold> createState() => _FoldState();
}

class _FoldState extends State<_Fold> {
  bool _open = false;

  void _flip() => setState(() => _open = !_open);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          label: '${widget.title} ${widget.value}',
          button: true,
          expanded: _open,
          onTap: _flip,
          excludeSemantics: true,
          child: InkWell(
            onTap: _flip,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      style: const TextStyle(fontSize: 14),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(widget.value, style: _strong),
                  const SizedBox(width: 4),
                  Icon(
                    _open
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    color: AppColors.muted,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 12),
            child: widget.child,
          ),
      ],
    );
  }
}
