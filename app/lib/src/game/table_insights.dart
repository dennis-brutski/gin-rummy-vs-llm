import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gin_engine/gin_engine.dart';

import '../models/bot_catalog.dart';
import '../models/move_chances.dart';
import '../models/net_asset.dart';
import '../settings.dart';
import 'game_controller.dart';

/// A thinking bot's look at your moves; null when [stop] completed
/// first.
typedef LookAheadRun =
    Future<LookAhead?> Function(
      PlayerView view,
      List<Action> legal, {
      required Future<void> stop,
    });

/// What the debug settings show on the table, without widgets: the
/// opponent's guess of your hand and what the bots think of each of
/// your moves, for the state the game is in. Loads and works out nothing
/// while a setting is off.
///
/// Follows the game and the settings, and tells its listeners when either
/// changes or the guessing network is loaded. [dispose] stops following them.
class TableInsights extends ChangeNotifier {
  TableInsights({
    required this.controller,
    required this.settings,
    Future<NetWeights> Function()? guessWeights,
    this._level1Bot = newLevel1Player,
    LookAheadRun? lookAhead,
    LookAheadRun? level3LookAhead,
  }) : _guessWeights = guessWeights ?? NetAsset.handGuess.load,
       _lookAhead = lookAhead ?? newLevel2Player().lookAhead,
       _level3LookAhead = level3LookAhead ?? newLevel3Player().lookAhead,
       _guessOn = settings.showGuess {
    if (_guessOn) _loadGuessNet();
    _followTurn();
    controller.addListener(_gameChanged);
    settings.addListener(_settingsChanged);
  }

  final GameController controller;
  final Settings settings;

  /// Loads the guessing network for [Settings.showGuess].
  final Future<NetWeights> Function() _guessWeights;

  /// Makes the Level 1 bot of [Settings.showNeuralMoves].
  final NetPlayer Function() _level1Bot;

  /// Ask the Level 2 bot and the Level 3 bot, by [Settings.level3Moves].
  final LookAheadRun _lookAhead;
  final LookAheadRun _level3LookAhead;

  /// [Settings.showGuess] as last followed, to see when it is switched on.
  bool _guessOn;

  /// The guessing network, once loaded.
  NetWeights? _guessNet;

  /// The state [_guesses] were worked out for.
  GameState? _guessedFor;
  Map<Card, double>? _guesses;

  /// The Level 1 bot, made when first needed.
  late final NetPlayer _bot = _level1Bot();

  /// The state [_moveChances] were worked out for.
  GameState? _scoredFor;
  MoveChances? _moveChances;

  /// The state a thinking bot was last asked about, whether that was the
  /// Level 3 bot, and what stops it while it thinks.
  GameState? _lookedAt;
  bool _lookedLevel3 = false;
  Completer<void>? _stop;

  bool _disposed = false;

  int get _you => controller.humanSeat ?? 0;

  /// For each card of your hand, how likely the opponent's guessing network
  /// thinks you hold it, from what the opponent has seen; worked out once per
  /// state. Null when off, before the network is loaded or once the hand is
  /// over.
  Map<Card, double>? get guesses {
    final s = controller.state;
    final net = _guessNet;
    if (!settings.showGuess || net == null || s.isHandOver) return null;
    if (!identical(s, _guessedFor)) {
      final hand = s.hands[_you];
      // 11 cards while you discard: the chances add up to your hand's size.
      final chances = guessChances(
        viewFor(s, 1 - _you),
        net,
        handSize: hand.length,
      );
      _guessedFor = s;
      _guesses = {for (final card in hand) card: chances[card]!};
    }
    return _guesses;
  }

  /// Whether the thinking bot is still at work on your moves.
  bool get lookingAhead => _stop != null;

  /// At first how likely the Level 1 bot is to choose each of your legal moves
  /// and the move it would play; once the thinking bot is done, your
  /// chance to win after each move it compared, and its move. When it had
  /// nothing to compare, only the marked move is its own. Both see only what
  /// you see; worked out once per state. Null when off or when it is not your
  /// turn.
  MoveChances? get moveChances {
    final s = controller.state;
    final legal = controller.humanLegal;
    if (!settings.showNeuralMoves || legal.isEmpty) return null;
    if (!identical(s, _scoredFor)) {
      final view = viewFor(s, _you);
      final chances = _bot.chances(view, legal);
      _moveChances = MoveChances({
        for (final a in legal) a: chances[a.id]!,
      }, _bot.decideNow(view, legal).action);
      _scoredFor = s;
    }
    return _moveChances;
  }

  void _gameChanged() {
    _followTurn();
    notifyListeners();
  }

  /// Asks the thinking bot about your turn, once per state and bot, and stops
  /// it when that turn is over: the opponent needs the processor then.
  void _followTurn() {
    final yours = settings.showNeuralMoves && controller.humanLegal.isNotEmpty;
    final s = yours ? controller.state : null;
    final level3 = settings.level3Moves;
    if (identical(s, _lookedAt) && (s == null || level3 == _lookedLevel3)) return;
    _stopLooking();
    _lookedAt = s;
    _lookedLevel3 = level3;
    if (s != null) unawaited(_look(s, controller.humanLegal));
  }

  Future<void> _look(GameState s, List<Action> legal) async {
    final stop = _stop = Completer<void>();
    // Back to the first view when a setting was switched on the same turn.
    _scoredFor = null;
    LookAhead? look;
    try {
      final ask = _lookedLevel3 ? _level3LookAhead : _lookAhead;
      look = await ask(viewFor(s, _you), legal, stop: stop.future);
    } on Object catch (e) {
      debugPrint('No look ahead: $e');
    }
    if (stop.isCompleted) return;
    _stop = null;
    if (look != null) {
      final (:move, :winChances) = look;
      _moveChances = winChances.isEmpty
          ? MoveChances(moveChances!.chances, move)
          : MoveChances(winChances, move, toWin: true);
      _scoredFor = s;
    }
    notifyListeners();
  }

  void _stopLooking() {
    _stop?.complete();
    _stop = null;
  }

  void _settingsChanged() {
    final guessOn = settings.showGuess;
    if (guessOn && !_guessOn) _loadGuessNet();
    _guessOn = guessOn;
    _followTurn();
    notifyListeners();
  }

  /// Loads the guessing network unless it is there. Without it there is no
  /// guess.
  void _loadGuessNet() {
    if (_guessNet != null) return;
    _guessWeights().then((net) {
      if (_disposed) return;
      _guessNet = net;
      notifyListeners();
    }, onError: (Object e) => debugPrint('Guess weights not loaded: $e'));
  }

  @override
  void dispose() {
    _disposed = true;
    _stopLooking();
    controller.removeListener(_gameChanged);
    settings.removeListener(_settingsChanged);
    super.dispose();
  }
}
