import 'package:material_ui/material_ui.dart';

import 'sections_screen.dart';

/// The rules as `gin_engine` plays them, from the spec's "Game rules". If
/// the two ever differ, the engine is right and this text follows it.
const rulesSections = <(String, List<String>)>[
  (
    'The deal',
    [
      'Two players, 52 cards, 10 each.',
      'Ace is low: A-2-3 is a run, Q-K-A is not.',
      'Face cards count 10, ace 1, the others their number.',
    ],
  ),
  (
    'Melds',
    [
      'A set is 3 or 4 cards of one rank.',
      'A run is 3 or more cards in a row in one suit.',
      'Cards in no meld are deadwood.',
    ],
  ),
  (
    'Your turn',
    [
      'Draw one card from the stock or the discard pile, then discard one.',
      'First turn: the non-dealer may take the upcard; if they pass the '
          'dealer may; if both pass the non-dealer draws from the stock.',
    ],
  ),
  (
    'Ending a hand',
    [
      'Knock with deadwood 10 or less, then the other player lays off on '
          'your melds.',
      'Gin: no deadwood, 25 bonus, no lay-offs.',
      'Big gin: all 11 cards melded after the draw, 31 bonus.',
      'Undercut: the defender has as little deadwood as the knocker or less '
          'and scores the difference plus 25.',
      'Only 2 cards left in the stock and nobody knocked: the hand is a '
          'draw.',
      '20 turns in a row in which nobody drew from the stock, both players '
          'counted together: the hand is a draw too.',
    ],
  ),
  ('Winning', ['First to 100 wins: 100 bonus, plus 25 for each hand won.']),
];

/// How gin rummy is played in this app: [rulesSections].
class RulesScreen extends StatelessWidget {
  const RulesScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      const SectionsScreen(title: 'Rules', sections: rulesSections);
}
