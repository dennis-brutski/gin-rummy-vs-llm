import 'package:gin_engine/gin_engine.dart';

import 'background_teacher.dart';
import 'opponent.dart';

/// A bot of the engine that can be played without a download.
class BotInfo implements Opponent {
  const BotInfo({
    required this.id,
    required this.label,
    required this.detail,
    required this.newPlayer,
  });

  @override
  final String id;
  @override
  final String label;
  @override
  final String detail;

  /// Makes the engine player that decides its moves.
  final Player Function() newPlayer;
}

const greedyBot = BotInfo(
  id: 'greedy',
  label: 'Greedy bot',
  detail: 'Knocks as soon as it can',
  newPlayer: GreedyPlayer.new,
);

/// The bots offered wherever an opponent is picked, in this order: the
/// difficulty ladder, easy to master.
const List<BotInfo> builtInBots = [
  greedyBot,
  BotInfo(
    id: 'careful',
    label: 'Careful bot',
    detail: 'Plans ahead, reads your discards',
    newPlayer: CarefulPlayer.new,
  ),
  BotInfo(
    id: 'teacher',
    label: 'Teacher bot',
    detail: 'Strongest; slow, thinks up to ten seconds a move',
    newPlayer: BackgroundTeacher.new,
  ),
];

/// The built-in bot with [id], or null.
BotInfo? botById(String id) {
  for (final b in builtInBots) {
    if (b.id == id) return b;
  }
  return null;
}
