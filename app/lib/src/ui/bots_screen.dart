import 'package:material_ui/material_ui.dart';

import 'sections_screen.dart';

/// What the page's title and the button that opens it say.
const botsScreenTitle = 'How the bots think';

/// What the networks and the search of the built-in bots are.
const _botsSections = <(String, List<String>)>[
  (
    'Network',
    [
      'It looks at everything the bot can see and rates each move.',
      'It learned by playing against itself, and later from its own searches.',
      'net1024 means that its two layers have 1,024 units each. Wider can '
          'hold more, but takes longer to calculate.',
      'r4 means the fourth round of training.',
    ],
  ),
  (
    'Monte Carlo search',
    [
      "The bot can't see your cards, so it imagines many hands you might hold.",
      'It plays each of its best moves out against them to the end of the '
          'hand, and takes the move that wins the game most often.',
    ],
  ),
  (
    'Deals',
    [
      'How many hands it imagines: fewer when one move is clearly best, more '
          "when it's close.",
    ],
  ),
  (
    'Networks in this version',
    ['Level 1 and 2: net512-r1.', 'Level 3: net1024-r4.'],
  ),
];

/// Explains how the built-in bots pick their moves.
class BotsScreen extends StatelessWidget {
  const BotsScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      const SectionsScreen(title: botsScreenTitle, sections: _botsSections);
}
