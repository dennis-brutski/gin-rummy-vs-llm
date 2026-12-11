import 'dart:math' as math;

import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import 'playing_card.dart';
import 'theme.dart';

const double _cardWidth = 52;
const double _cardHeight = _cardWidth * 74 / 52 + 10; // with the lift
const double _groupGap = 12;

/// Your hand: the best melds (from `bestMelds`) in a row above, the loose
/// cards below with a dashed outline, and the `Deadwood N` total.
class HandView extends StatelessWidget {
  const HandView({
    super.key,
    required this.cards,
    this.selected,
    this.onTap,
    this.title = 'Your hand',
  });

  final List<engine.Card> cards;

  /// The heading beside the deadwood total.
  final String title;
  final engine.Card? selected;
  final ValueChanged<engine.Card>? onTap;

  @override
  Widget build(BuildContext context) {
    final best = engine.bestMelds(cards);
    final melds = [
      for (final m in best.melds) [...m]..sort(_byRank),
    ]..sort((a, b) => _byRank(a.first, b.first));
    final loose = [...best.deadwood]..sort(_bySuitThenRank);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: 'Space Grotesk',
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text,
                ),
              ),
            ),
            Text.rich(
              TextSpan(
                text: 'Deadwood ',
                children: [
                  TextSpan(
                    text: '${best.deadwoodPoints}',
                    style: const TextStyle(
                      color: AppColors.amber,
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                ],
              ),
              maxLines: 1,
              style: const TextStyle(fontSize: 13, color: AppColors.muted),
            ),
          ],
        ),
        if (melds.isNotEmpty) ...[
          const SizedBox(height: 4),
          _CardRow(
            groups: melds,
            captions: [for (final m in melds) _isRun(m) ? 'Run' : 'Set'],
            maxStep: 26,
            selected: selected,
            onTap: onTap,
          ),
        ],
        if (loose.isNotEmpty) ...[
          const SizedBox(height: 2),
          _CardRow(
            groups: [loose],
            maxStep: 38,
            loose: true,
            selected: selected,
            onTap: onTap,
          ),
        ],
      ],
    );
  }
}

/// A run is one suit in sequence; a set is one rank.
bool _isRun(List<engine.Card> meld) =>
    meld.every((c) => c.suit == meld.first.suit);

int _byRank(engine.Card a, engine.Card b) =>
    a.rank != b.rank ? a.rank - b.rank : a.suit.index - b.suit.index;

int _bySuitThenRank(engine.Card a, engine.Card b) =>
    a.suit != b.suit ? a.suit.index - b.suit.index : a.rank - b.rank;

/// Groups of overlapping cards side by side, each with its caption below
/// when [captions] is given; the overlap tightens to fit the width.
class _CardRow extends StatelessWidget {
  const _CardRow({
    required this.groups,
    this.captions,
    required this.maxStep,
    this.loose = false,
    this.selected,
    this.onTap,
  });

  final List<List<engine.Card>> groups;
  final List<String>? captions;
  final double maxStep;
  final bool loose;
  final engine.Card? selected;
  final ValueChanged<engine.Card>? onTap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = groups.fold(0, (n, g) => n + g.length);
        final g = groups.length;
        final fixed = g * _cardWidth + (g - 1) * _groupGap;
        final overlaps = count - g;
        final step = overlaps == 0
            ? 0.0
            : math.max(
                4.0,
                math.min(maxStep, (constraints.maxWidth - fixed) / overlaps),
              );
        final children = <Widget>[];
        var x = 0.0;
        for (final group in groups) {
          for (var i = 0; i < group.length; i++) {
            final card = group[i];
            children.add(
              Positioned(
                left: x,
                top: 0,
                child: PlayingCard(
                  card: card,
                  loose: loose,
                  selected: card == selected,
                  onTap: onTap == null ? null : () => onTap!(card),
                ),
              ),
            );
            x += i == group.length - 1 ? _cardWidth + _groupGap : step;
          }
        }
        final cards = SizedBox(
          height: _cardHeight,
          child: Stack(clipBehavior: Clip.none, children: children),
        );
        final captions = this.captions;
        if (captions == null) return cards;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            cards,
            const SizedBox(height: 4),
            Row(
              children: [
                for (var i = 0; i < groups.length; i++) ...[
                  if (i > 0) const SizedBox(width: _groupGap),
                  SizedBox(
                    width: _cardWidth + step * (groups[i].length - 1),
                    child: Text(
                      captions[i],
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      softWrap: false,
                      style: const TextStyle(
                        fontSize: 11,
                        letterSpacing: 0.66,
                        color: AppColors.muted,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        );
      },
    );
  }
}
