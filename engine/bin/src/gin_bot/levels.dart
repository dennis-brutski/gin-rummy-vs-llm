import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/win_chances.dart';

import '../fast_net.dart';
import 'native_deals.dart';

/// How strong our bot plays.
enum Level {
  one(1, 'net512-r1', 'no search'),
  two(2, 'net512-r1', '60–960 deals'),
  three(3, 'net1024-r4', '120–1,920 deals');

  const Level(this.number, this.network, this.search);

  final int number;

  /// Its name on the command line and in results.
  String get id => 'level$number';

  /// The name of its network; the file has `.bin` after it.
  final String network;

  /// How many deals it imagines for a move.
  final String search;
}

/// The networks and the native library in [folder], each loaded when it is
/// first needed. A missing file throws a [FileSystemException] with its path.
///
/// Another isolate can take it, with what is loaded by then: the native
/// networks are shared.
final class BotFiles {
  BotFiles(this.folder);

  final String folder;
  final _weights = <String, NetWeights>{};

  /// Where the native networks are, by name.
  final _addresses = <String, int>{};

  /// The network that plays at [level].
  NetWeights playing(Level level) =>
      _load(level.network, inputs: netInputs, outputs: netOutputs);

  /// The network that deals the hands a search imagines.
  NetWeights get dealing =>
      _load('hand-deal', inputs: dealInputs, outputs: dealOutputs);

  /// [playing] in native code.
  FastNet playouts(Level level) {
    final library = _existing('libfastnet.so');
    final address = _addresses[level.network] ??= FastNet(
      NativeLibrary(library),
      playing(level),
    ).address;
    return fastNetAt(library, address);
  }

  NetWeights _load(String name, {required int inputs, required int outputs}) =>
      _weights[name] ??= NetWeights.load(
        _existing('$name.bin'),
        inputs: inputs,
        outputs: outputs,
      );

  String _existing(String name) {
    final path = '$folder/$name';
    if (!File(path).existsSync()) {
      throw FileSystemException('The file is missing', path);
    }
    return path;
  }
}

/// The bot of [level], whose search, if it has one, gets its random numbers
/// from [seed]. It may go big gin: see [ContestRules].
Player levelPlayer(Level level, BotFiles files, {required int seed}) {
  final net = files.playing(level);
  DealsWork work(WinChances table) => nativeDeals(
    playouts: files.playouts(level),
    dealing: files.dealing,
    table: table,
    seed: seed,
  );
  return switch (level) {
    Level.one => NetPlayer.withWeights(net),
    Level.two => NetSearchPlayer(
      net: net,
      dealing: files.dealing,
      seed: seed,
      work: work(WinChances.careful),
    ),
    Level.three => NetSearchPlayer.mega(
      net: net,
      dealing: files.dealing,
      seed: seed,
      work: work(WinChances.neural),
    ),
  };
}

/// Plays as [player] by the rules of the contest, which have no big gin:
/// [player] never sees it among the legal moves.
final class ContestRules implements Player {
  ContestRules(this.player);

  final Player player;

  @override
  String get name => player.name;

  // Whoever may go big gin may also go gin, so a move is always left.
  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) =>
      player.decide(view, [
        for (final action in legal)
          if (action is! BigGin) action,
      ]);
}
