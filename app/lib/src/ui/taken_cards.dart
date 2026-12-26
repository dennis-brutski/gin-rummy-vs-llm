import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import 'suit_mark.dart';
import 'theme.dart';

/// `Took` and small cards: those the opponent took from the discard pile in
/// this hand, faded once discarded again. `nothing yet` while there are none,
/// just as high. More than fit in a line go on in the next.
class TakenCards extends StatelessWidget {
  const TakenCards(this.cards, {super.key});

  final List<engine.TakenCard> cards;

  static const double _gap = 4;

  /// The gap after `Took`.
  static const double _afterTitle = 8;

  @override
  Widget build(BuildContext context) {
    const title = Text(
      'Took',
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: AppColors.teal,
      ),
    );
    return Semantics(
      container: true,
      label: _spoken,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: _SmallCard.height),
        child: cards.isEmpty
            ? const Row(
                children: [
                  title,
                  SizedBox(width: _afterTitle),
                  Expanded(
                    child: Text(
                      'nothing yet',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: AppColors.muted),
                    ),
                  ),
                ],
              )
            : SizedBox(
                width: double.infinity,
                child: Wrap(
                  spacing: _gap,
                  runSpacing: _gap,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(right: _afterTitle - _gap),
                      child: title,
                    ),
                    for (final (:card, :held) in cards)
                      Opacity(
                        opacity: held ? 1 : 0.4,
                        child: _SmallCard(card, key: ValueKey('taken-$card')),
                      ),
                  ],
                ),
              ),
      ),
    );
  }

  /// The line as one text. A semicolon keeps a card discarded again apart
  /// from its neighbours.
  String get _spoken {
    if (cards.isEmpty) return 'Opponent took: nothing yet';
    final text = StringBuffer('Opponent took: ');
    for (final (i, (:card, :held)) in cards.indexed) {
      if (i > 0) text.write(held && cards[i - 1].held ? ', ' : '; ');
      text.write(_name(card));
      if (!held) text.write(', discarded again');
    }
    return text.toString();
  }

  static String _name(engine.Card card) {
    final rank = switch (card.rank) {
      1 => 'ace',
      11 => 'jack',
      12 => 'queen',
      13 => 'king',
      final n => '$n',
    };
    return '$rank of ${card.suit.name}';
  }
}

/// A card's rank and suit side by side. Like the large cards it ignores the
/// system text size, so that many fit.
class _SmallCard extends StatelessWidget {
  const _SmallCard(this.card, {super.key});

  final engine.Card card;

  static const double height = 26;

  @override
  Widget build(BuildContext context) {
    final color = suitColor(card.suit);
    return Container(
      height: height,
      constraints: const BoxConstraints(minWidth: 34),
      padding: const EdgeInsets.symmetric(horizontal: 2),
      decoration: BoxDecoration(
        color: AppColors.cardFace,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            cardRank(card),
            maxLines: 1,
            softWrap: false,
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              fontFamily: 'Space Grotesk',
              fontSize: 15,
              fontWeight: FontWeight.w700,
              height: 1.2,
              letterSpacing: -0.6,
              color: color,
            ),
          ),
          const SizedBox(width: 2),
          SuitMark(suit: card.suit, color: color, size: 12),
        ],
      ),
    );
  }
}
