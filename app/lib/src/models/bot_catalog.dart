import 'package:gin_engine/gin_engine.dart';

import 'background_net_search.dart';
import 'background_teacher.dart';
import 'neural_bot.dart';
import 'opponent.dart';

/// A bot of the engine that can be played without a download.
class BotInfo implements Opponent {
  const BotInfo({
    required this.id,
    required this.label,
    required this.level,
    required this.description,
    required this.detail,
    required this.newPlayer,
  });

  @override
  final String id;
  @override
  final String label;
  @override
  final Level level;
  @override
  final String description;
  @override
  final String detail;

  /// Makes the engine player that decides its moves.
  final Player Function() newPlayer;
}

const _instant = 'Built in · instant';

const greedyBot = BotInfo(
  id: 'greedy',
  label: 'Greedy bot',
  level: Level.easy,
  description:
      'Knocks the moment it can and never waits for gin. Good for learning '
      'the rules.',
  detail: _instant,
  newPlayer: GreedyPlayer.new,
);

/// The bots offered wherever an opponent is picked, in this order: the
/// difficulty ladder, easy to master.
const List<BotInfo> builtInBots = [
  greedyBot,
  BotInfo(
    id: 'careful',
    label: 'Careful bot',
    level: Level.medium,
    description:
        'Keeps cards that build melds, reads your discards and waits for a '
        'better knock.',
    detail: _instant,
    newPlayer: CarefulPlayer.new,
  ),
  BotInfo(
    id: 'teacher',
    label: 'Teacher bot',
    level: Level.hard,
    description:
        'Plays each move out hundreds of times before it picks one, so a '
        'move can take up to 10 seconds.',
    detail: 'Built in · up to 10 s a move',
    newPlayer: BackgroundTeacher.new,
  ),
  BotInfo(
    id: 'neural',
    label: 'Neural bot',
    level: Level.hardest,
    description:
        'A small neural network that got better by playing against itself. '
        'It answers at once.',
    detail: _instant,
    newPlayer: newNeuralPlayer,
  ),
  BotInfo(
    id: 'neural-search',
    label: 'Thinking Neural bot',
    level: Level.hardest,
    description:
        'The Neural bot, but it plays its best moves out against hands you '
        'might hold before it picks one. The strongest bot.',
    detail: 'Built in · can think for a minute',
    newPlayer: BackgroundNetSearch.new,
  ),
];

/// The built-in bot with [id], or null.
BotInfo? botById(String id) {
  for (final b in builtInBots) {
    if (b.id == id) return b;
  }
  return null;
}
