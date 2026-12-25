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
    required this.description,
    required this.detail,
    required this.newPlayer,
  });

  @override
  final String id;
  @override
  final String label;
  @override
  final String description;
  @override
  final String detail;

  /// Makes the engine player that decides its moves.
  final Player Function() newPlayer;
}

/// Plays wherever no opponent is picked and no model is installed.
const neuralBot = BotInfo(
  id: 'neural',
  label: 'Neural bot',
  description:
      'A small neural network that got better by playing against itself. '
      'It answers at once.',
  detail: 'Built in · instant',
  newPlayer: newNeuralPlayer,
);

/// The bots offered wherever an opponent is picked, in this order.
const List<BotInfo> builtInBots = [
  neuralBot,
  BotInfo(
    id: 'neural-search',
    label: 'Thinking Neural bot',
    description:
        'The Neural bot, but it plays its best moves out against hands you '
        'might hold before it picks one.',
    detail: 'Built in · thinks a few seconds',
    newPlayer: newThinkingNeuralPlayer,
  ),
  BotInfo(
    id: 'mega',
    label: 'Mega bot',
    description:
        'Thinks like the Thinking Neural bot, but longer and with larger '
        'networks. The strongest bot.',
    detail: 'Built in · thinks longest',
    newPlayer: newMegaPlayer,
  ),
];

/// All processor cores but one, which is left to the screen.
final int _cores = max(1, Platform.numberOfProcessors - 1);

/// The Neural bot, deciding on the main isolate: a move takes about a
/// millisecond. Throws a [StateError] before [NetAsset.neuralBot] is loaded.
NetPlayer newNeuralPlayer() => NetPlayer.withWeights(NetAsset.neuralBot.loaded);

/// The Thinking Neural bot: the engine's [NetSearchPlayer] with the Neural
/// bot's network, in the background.
BackgroundPlayer newThinkingNeuralPlayer({int? seed}) => BackgroundPlayer(
  name: 'neural-search',
  seed: seed,
  nets: [NetAsset.neuralBot.load, NetAsset.handDeal.load],
  newPlayer: _thinkingNeural,
);

/// It still runs in an isolate of its own: choosing the moves and copying the
/// weights for the others would hold the screen up.
NetSearchPlayer _thinkingNeural(int seed, List<NetWeights> nets) =>
    NetSearchPlayer(
      net: nets[0],
      dealing: nets[1],
      seed: seed,
      cores: _cores,
    );

/// The Mega bot: [NetSearchPlayer.mega], whose large network picks the moves
/// and whose smaller one plays them out, in the background.
BackgroundPlayer newMegaPlayer({int? seed}) => BackgroundPlayer(
  name: 'mega',
  seed: seed,
  nets: [
    NetAsset.megaMoves.load,
    NetAsset.megaPlayouts.load,
    NetAsset.handDeal.load,
  ],
  newPlayer: _mega,
);

NetSearchPlayer _mega(int seed, List<NetWeights> nets) => NetSearchPlayer.mega(
  net: nets[0],
  playouts: nets[1],
  dealing: nets[2],
  seed: seed,
  cores: _cores,
);

/// The built-in bot with [id], or null.
BotInfo? botById(String id) {
  for (final b in builtInBots) {
    if (b.id == id) return b;
  }
  return null;
}
