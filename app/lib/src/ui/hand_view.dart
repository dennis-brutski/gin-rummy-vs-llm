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
  const HandView({super.key, required this.cards, this.selected, this.onTap});

  final List<engine.Card> cards;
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
            const Expanded(
              child: Text(
                'Your hand',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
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

int _byRank(engine.Card a, engine.Card b) =>
    a.rank != b.rank ? a.rank - b.rank : a.suit.index - b.suit.index;

int _bySuitThenRank(engine.Card a, engine.Card b) =>
    a.suit != b.suit ? a.suit.index - b.suit.index : a.rank - b.rank;

/// Groups of overlapping cards side by side; the overlap tightens to fit
/// the width.
class _CardRow extends StatelessWidget {
  const _CardRow({
    required this.groups,
    required this.maxStep,
    this.loose = false,
    this.selected,
    this.onTap,
  });

  final List<List<engine.Card>> groups;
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
        return SizedBox(
          height: _cardHeight,
          child: Stack(clipBehavior: Clip.none, children: children),
        );
      },
    );
  }
}
