import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import 'playing_card.dart';
import 'theme.dart';

/// The stock, face down, beside the top of the discard pile.
class Piles extends StatelessWidget {
  const Piles({super.key, required this.stock, required this.discard});

  final int stock;
  final engine.Card? discard;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _Pile(
          caption: 'Stock',
          child: Semantics(
            label: 'Stock, $stock cards',
            excludeSemantics: true,
            child: const PlayingCard(card: null, faceUp: false, width: 46),
          ),
        ),
        const SizedBox(width: 22),
        _Pile(
          caption: 'Discard',
          child: discard == null
              ? Semantics(
                  label: 'Discard pile, empty',
                  excludeSemantics: true,
                  child: Container(
                    width: 46,
                    height: 46 * 74 / 52,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: AppColors.border),
                    ),
                  ),
                )
              : PlayingCard(card: discard, width: 46),
        ),
      ],
    );
  }
}

class _Pile extends StatelessWidget {
  const _Pile({required this.caption, required this.child});

  final String caption;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        child,
        const SizedBox(height: 4),
        Text(
          caption,
          style: const TextStyle(fontSize: 11, color: AppColors.muted),
        ),
      ],
    );
  }
}
