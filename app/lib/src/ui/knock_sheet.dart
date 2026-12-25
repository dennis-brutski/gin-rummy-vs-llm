import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import 'hand_parts.dart';
import 'playing_card.dart';
import 'theme.dart';

/// The cards not in [seen] that extend one of [melds], by rank, then suit:
/// what the opponent could lay off, as far as you can know.
List<engine.Card> cardsToAdd(
  List<List<engine.Card>> melds,
  Set<engine.Card> seen,
) {
  final inMelds = {for (final m in melds) ...m};
  return [
    for (final c in engine.sortCards(engine.fullDeck()))
      if (!seen.contains(c) &&
          !inMelds.contains(c) &&
          melds.any((m) => engine.isMeld([...m, c])))
        c,
  ];
}

/// Asks which of [choices] (lowest deadwood first) you lay down when you
/// knock. [onTable] are the melds on your table without the discard: the
/// choice with exactly those is marked. [seen] are the cards you know are
/// not the opponent's (your hand and the discard pile).
///
/// Null when closed without choosing (`Back`, the system back button or a
/// tap outside).
Future<engine.MeldResult?> showKnockSheet(
  BuildContext context, {
  required List<engine.MeldResult> choices,
  required List<List<engine.Card>> onTable,
  required Set<engine.Card> seen,
}) => showModalBottomSheet<engine.MeldResult>(
  context: context,
  backgroundColor: AppColors.surface,
  isScrollControlled: true,
  useSafeArea: true,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
  ),
  builder: (_) => _KnockSheet(choices: choices, onTable: onTable, seen: seen),
);

class _KnockSheet extends StatefulWidget {
  const _KnockSheet({
    required this.choices,
    required this.onTable,
    required this.seen,
  });

  final List<engine.MeldResult> choices;
  final List<List<engine.Card>> onTable;
  final Set<engine.Card> seen;

  @override
  State<_KnockSheet> createState() => _KnockSheetState();
}

class _KnockSheetState extends State<_KnockSheet> {
  var _pick = 0;

  /// Set by the first close, so a second fast tap pops nothing more.
  var _done = false;

  void _close(engine.MeldResult? result) {
    if (_done) return;
    _done = true;
    Navigator.of(context).pop(result);
  }

  static String _key(List<List<engine.Card>> melds) =>
      (melds.map((m) => engine.sortCards(m).join(' ')).toList()..sort()).join(
        '/',
      );

  @override
  Widget build(BuildContext context) {
    final choices = widget.choices;
    final table = _key(widget.onTable);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
    );
    const size = Size.fromHeight(52);
    const label = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Which melds do you lay down?',
            style: TextStyle(
              fontFamily: 'Space Grotesk',
              fontSize: 22,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < choices.length; i++) ...[
                    if (i > 0) const SizedBox(height: 12),
                    _Choice(
                      tag: [
                        i == 0 ? 'Lowest deadwood' : 'Another way',
                        if (_key(choices[i].melds) == table) 'your table now',
                      ].join(' · '),
                      choice: choices[i],
                      adds: cardsToAdd(choices[i].melds, widget.seen),
                      selected: i == _pick,
                      onTap: () => setState(() => _pick = i),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: size,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    shape: shape,
                    backgroundColor: AppColors.surface,
                  ),
                  onPressed: () => _close(null),
                  child: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('Back', maxLines: 1, style: label),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: size,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    shape: shape,
                  ),
                  onPressed: () => _close(choices[_pick]),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Knock with ${choices[_pick].deadwoodPoints}',
                      maxLines: 1,
                      style: label,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One way to knock: its tag, deadwood, melds and what the opponent could
/// add.
class _Choice extends StatelessWidget {
  const _Choice({
    required this.tag,
    required this.choice,
    required this.adds,
    required this.selected,
    required this.onTap,
  });

  final String tag;
  final engine.MeldResult choice;
  final List<engine.Card> adds;
  final bool selected;
  final VoidCallback onTap;

  static const double _cardWidth = 36;
  static const double _step = 24;

  @override
  Widget build(BuildContext context) {
    const quiet = TextStyle(fontSize: 14, color: AppColors.muted);
    return Semantics(
      button: true,
      selected: selected,
      container: true,
      child: Material(
        color: AppColors.ground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: selected ? AppColors.amber : AppColors.border,
            width: 2,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text(tag, style: quiet),
                    Text.rich(
                      TextSpan(
                        text: 'Deadwood ',
                        children: [
                          TextSpan(
                            text: '${choice.deadwoodPoints}',
                            style: const TextStyle(
                              fontFamily: 'Space Grotesk',
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: AppColors.amber,
                            ),
                          ),
                        ],
                      ),
                      style: quiet,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ExcludeSemantics(
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    children: [for (final m in choice.melds) _meld(m)],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Your opponent could add: '
                  '${adds.isEmpty ? 'nothing' : adds.join(', ')}',
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: AppColors.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _meld(List<engine.Card> meld) {
    final cards = engine.sortCards(meld);
    final height = cardHeight(_cardWidth) + cardLift;
    return SizedBox(
      width: _cardWidth + (cards.length - 1) * _step,
      height: height,
      child: Stack(
        children: [
          for (var i = 0; i < cards.length; i++)
            Positioned(
              left: i * _step,
              top: 0,
              child: PlayingCard(card: cards[i], width: _cardWidth),
            ),
        ],
      ),
    );
  }
}
