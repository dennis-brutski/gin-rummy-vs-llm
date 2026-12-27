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
    required this.network,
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

  /// The name of the network that picks its moves: the width of its layers and
  /// its round of training. The log's game line has it.
  final String network;

  /// Makes the engine player that decides its moves.
  final Player Function() newPlayer;
}

/// Plays wherever no opponent is picked and no model is installed. Moves
/// without a search.
const level1Bot = BotInfo(
  id: 'level1',
  label: 'Level 1 bot',
  description:
      'Plays by instinct: its network looks at the cards once and picks a '
      'move.',
  detail: 'net512-r1 · no search · instant',
  network: 'net512-r1',
  newPlayer: newLevel1Player,
);

/// The faster of the two bots that search before they move.
const level2Bot = BotInfo(
  id: 'level2',
  label: 'Level 2 bot',
  description: 'Tries its 4 best moves against hands you might hold.',
  detail: 'net512-r1 · Monte Carlo, 60–960 deals · a few seconds',
  network: 'net512-r1',
  newPlayer: newLevel2Player,
);

/// The slower of the two bots that search before they move: more moves, more
/// deals and a larger network.
const level3Bot = BotInfo(
  id: 'level3',
  label: 'Level 3 bot',
  description: 'Tries its 8 best moves, with a larger network and more hands.',
  detail: 'net1024-r4 · Monte Carlo, 120–1,920 deals · slowest',
  network: 'net1024-r4',
  newPlayer: newLevel3Player,
);

/// The bots offered wherever an opponent is picked, in this order.
const List<BotInfo> builtInBots = [level1Bot, level2Bot, level3Bot];

/// How many of [processors] cores a thinking bot searches on: all but two.
/// Flutter draws each frame on two threads, the UI and the raster thread, and
/// both need a core at the same time for smooth animations. The moves are the
/// same on any number.
int searchCores(int processors) => max(1, processors - 2);

final int _cores = searchCores(Platform.numberOfProcessors);

/// The Level 1 bot, deciding on the main isolate: a move takes about a
/// millisecond. Throws a [StateError] before [NetAsset.net512] is loaded.
NetPlayer newLevel1Player() => NetPlayer.withWeights(NetAsset.net512.loaded);

/// The Level 2 bot: the engine's [NetSearchPlayer] with the Level 1
/// bot's network, in the background.
BackgroundPlayer newLevel2Player({int? seed}) => BackgroundPlayer(
  name: 'level2',
  seed: seed,
  nets: [NetAsset.net512, NetAsset.handDeal],
  newPlayer: _level2,
);

NetSearchPlayer _level2(int seed, List<NetWeights> nets) =>
    NetSearchPlayer(net: nets[0], dealing: nets[1], seed: seed, cores: _cores);

/// The Level 3 bot: [NetSearchPlayer.mega] with its own network, in the
/// background.
BackgroundPlayer newLevel3Player({int? seed}) => BackgroundPlayer(
  name: 'level3',
  seed: seed,
  nets: [NetAsset.net1024, NetAsset.handDeal],
  newPlayer: _level3,
);

NetSearchPlayer _level3(int seed, List<NetWeights> nets) =>
    NetSearchPlayer.mega(
      net: nets[0],
      dealing: nets[1],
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
