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

/// The faster of the two bots that search before they move.
const thinkingNeuralBot = BotInfo(
  id: 'neural-search',
  label: 'Thinking Neural bot',
  description:
      'The Neural bot, but it plays its best moves out against hands you '
      'might hold before it picks one.',
  detail: 'Built in · thinks a few seconds',
  newPlayer: newThinkingNeuralPlayer,
);

/// The strongest bot, and the slowest.
const megaBot = BotInfo(
  id: 'mega',
  label: 'Mega bot',
  description:
      'Thinks like the Thinking Neural bot, but longer and with larger '
      'networks. The strongest bot.',
  detail: 'Built in · thinks longest',
  newPlayer: newMegaPlayer,
);

/// The bots offered wherever an opponent is picked, in this order.
const List<BotInfo> builtInBots = [
  neuralBot,
  thinkingNeuralBot,
  megaBot,
];

/// How many of [processors] cores a thinking bot searches on: all but two.
/// Flutter draws each frame on two threads, the UI and the raster thread, and
/// both need a core at the same time for smooth animations. The moves are the
/// same on any number.
int searchCores(int processors) => max(1, processors - 2);

final int _cores = searchCores(Platform.numberOfProcessors);

/// The Neural bot, deciding on the main isolate: a move takes about a
/// millisecond. Throws a [StateError] before [NetAsset.neuralBot] is loaded.
NetPlayer newNeuralPlayer() => NetPlayer.withWeights(NetAsset.neuralBot.loaded);

/// The Thinking Neural bot: the engine's [NetSearchPlayer] with the Neural
/// bot's network, in the background.
BackgroundPlayer newThinkingNeuralPlayer({int? seed}) => BackgroundPlayer(
  name: 'neural-search',
  seed: seed,
  nets: [NetAsset.neuralBot, NetAsset.handDeal],
  newPlayer: _thinkingNeural,
);

NetSearchPlayer _thinkingNeural(int seed, List<NetWeights> nets) =>
    NetSearchPlayer(net: nets[0], dealing: nets[1], seed: seed, cores: _cores);

/// The Mega bot: [NetSearchPlayer.mega], whose large network picks the moves
/// and whose smaller one plays them out, in the background.
BackgroundPlayer newMegaPlayer({int? seed}) => BackgroundPlayer(
  name: 'mega',
  seed: seed,
  nets: [NetAsset.megaMoves, NetAsset.megaPlayouts, NetAsset.handDeal],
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
