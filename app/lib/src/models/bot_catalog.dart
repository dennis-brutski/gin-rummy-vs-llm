import 'dart:io';
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';

import 'background_player.dart';
import 'net_asset.dart';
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
    newPlayer: newTeacherPlayer,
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
    detail: 'Built in · thinks a few seconds',
    newPlayer: newThinkingNeuralPlayer,
  ),
];

/// The Teacher bot: the engine's [TeacherPlayer], in the background.
BackgroundPlayer<TeacherPlayer> newTeacherPlayer({int? seed}) =>
    BackgroundPlayer(name: 'teacher', seed: seed, newPlayer: _teacher);

TeacherPlayer _teacher(int seed, List<NetWeights> _) =>
    TeacherPlayer(seed: seed);

/// The Neural bot, deciding on the main isolate: a move takes about a
/// millisecond. Throws a [StateError] before [NetAsset.neuralBot] is loaded.
NetPlayer newNeuralPlayer() => NetPlayer.withWeights(NetAsset.neuralBot.loaded);

/// The Thinking Neural bot: the engine's [NetSearchPlayer] with the Neural
/// bot's network, in the background.
BackgroundPlayer<NetSearchPlayer> newThinkingNeuralPlayer({int? seed}) =>
    BackgroundPlayer(
      name: 'neural-search',
      seed: seed,
      nets: [NetAsset.neuralBot.load, NetAsset.handDeal.load],
      newPlayer: _thinkingNeural,
    );

/// Shares the work over all processor cores but one, which is left to the
/// screen. It still runs in an isolate of its own: choosing the moves and
/// copying the weights for the others would hold the screen up.
NetSearchPlayer _thinkingNeural(int seed, List<NetWeights> nets) =>
    NetSearchPlayer(
      net: nets[0],
      dealing: nets[1],
      seed: seed,
      cores: max(1, Platform.numberOfProcessors - 1),
    );

/// The built-in bot with [id], or null.
BotInfo? botById(String id) {
  for (final b in builtInBots) {
    if (b.id == id) return b;
  }
  return null;
}
