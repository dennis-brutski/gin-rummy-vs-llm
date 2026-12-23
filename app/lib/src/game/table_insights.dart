import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gin_engine/gin_engine.dart';

import '../models/background_net_search.dart';
import '../models/hand_guess_net.dart';
import '../models/move_chances.dart';
import '../models/neural_bot.dart';
import '../settings.dart';
import 'game_controller.dart';

/// The Thinking Neural bot's look at your moves; null when [stop] completed
/// first.
typedef LookAheadRun =
    Future<LookAhead?> Function(
      PlayerView view,
      List<Action> legal, {
      required Future<void> stop,
    });

/// What the debug settings show on the table, without widgets: the
/// opponent's guess of your hand and what the Neural bots think of each of
/// your moves, for the state the game is in. Loads and works out nothing
/// while a setting is off.
///
/// Follows the game and the settings, and tells its listeners when either
/// changes or the guessing network is loaded. [dispose] stops following them.
class TableInsights extends ChangeNotifier {
  TableInsights({
    required this.controller,
    required this.settings,
    this._guessWeights = loadGuessWeights,
    this._neuralBot = newNeuralPlayer,
    LookAheadRun? lookAhead,
  }) : _lookAhead = lookAhead ?? BackgroundNetSearch().lookAhead,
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

  /// Makes the Neural bot of [Settings.showNeuralMoves].
  final NetPlayer Function() _neuralBot;

  /// Asks the Thinking Neural bot of [Settings.showNeuralMoves].
  final LookAheadRun _lookAhead;

  /// [Settings.showGuess] as last followed, to see when it is switched on.
  bool _guessOn;

  /// The guessing network, once loaded.
  NetWeights? _guessNet;

  /// The state [_guesses] were worked out for.
  GameState? _guessedFor;
  Map<Card, double>? _guesses;

  /// The Neural bot, made when first needed.
  late final NetPlayer _bot = _neuralBot();

  /// The state [_moveChances] were worked out for.
  GameState? _scoredFor;
  MoveChances? _moveChances;

  /// The state the Thinking Neural bot was last asked about, and what stops it
  /// while it thinks.
  GameState? _lookedAt;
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
    if (!settings.showGuess ||
        net == null ||
        s.phase == Phase.handOver ||
        s.phase == Phase.gameOver) {
      return null;
    }
    if (!identical(s, _guessedFor)) {
      final hand = s.hands[_you];
      // 11 cards while you discard: the chances add up to your hand's size.
      final chances = guessChances(
        viewFor(s, 1 - _you),
        net,
        handSize: hand.length,
      );
      _guessedFor = s;
      _guesses = {
        // The chances are by card bit: suit × 13 + rank − 1.
        for (final card in hand)
          card: chances[card.suit.index * 13 + card.rank - 1],
      };
    }
    return _guesses;
  }

  /// Whether the Thinking Neural bot is still thinking about your moves.
  bool get lookingAhead => _stop != null;

  /// At first how likely the Neural bot is to choose each of your legal moves
  /// and the move it would play; once the Thinking Neural bot is done, your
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

  /// Asks the Thinking Neural bot about your turn, once per state, and stops
  /// it when that turn is over: the opponent needs the processor then.
  void _followTurn() {
    final yours = settings.showNeuralMoves && controller.humanLegal.isNotEmpty;
    final s = yours ? controller.state : null;
    if (identical(s, _lookedAt)) return;
    _stopLooking();
    _lookedAt = s;
    if (s != null) unawaited(_look(s, controller.humanLegal));
  }

  Future<void> _look(GameState s, List<Action> legal) async {
    final stop = _stop = Completer<void>();
    // Back to the first view when the setting was switched off and on.
    _scoredFor = null;
    LookAhead? look;
    try {
      look = await _lookAhead(viewFor(s, _you), legal, stop: stop.future);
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
