import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gin_engine/gin_engine.dart';

import '../models/background_teacher.dart';
import '../models/hand_guess_net.dart';
import '../models/teacher_values.dart';
import '../settings.dart';
import 'game_controller.dart';

/// What the debug settings show on the table, without widgets: the
/// opponent's guess of your hand and the Teacher's values of your moves, for
/// the state the game is in. Loads and asks nothing while a setting is off.
///
/// Follows the game and the settings, and tells its listeners when either
/// changes or an answer comes in. [dispose] stops following them.
class TableInsights extends ChangeNotifier {
  TableInsights({
    required this.controller,
    required this.settings,
    this._guessWeights = loadGuessWeights,
    Player Function(int deals) teacher = overlayTeacher,
  }) : _makeTeacher = teacher,
       _guessOn = settings.showGuess,
       _deals = settings.teacherDeals {
    if (_guessOn) _loadGuessNet();
    _ask();
    controller.addListener(_gameChanged);
    settings.addListener(_settingsChanged);
  }

  final GameController controller;
  final Settings settings;

  /// Loads the guessing network for [Settings.showGuess].
  final Future<NetWeights> Function() _guessWeights;

  /// Makes the Teacher of [Settings.showTeacher] for a number of deals. A
  /// [StoppablePlayer] is stopped when its answer is no longer wanted.
  final Player Function(int deals) _makeTeacher;

  /// The settings last followed, to see which of them changed.
  bool _guessOn;
  int _deals;

  /// The guessing network, once loaded.
  NetWeights? _guessNet;

  /// The state [_guesses] were worked out for.
  GameState? _guessedFor;
  Map<Card, double>? _guesses;

  /// The Teacher, made when first asked.
  Player? _teacher;

  /// The state the Teacher was last asked about, the question itself (a
  /// fresh object each time, so a late answer is known) and what it said.
  GameState? _askedFor;
  Object? _question;
  TeacherValues? _values;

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

  /// The Teacher's values of your moves, not [TeacherValues.ready] while it
  /// thinks. Null when off or when you have no choice to make.
  TeacherValues? get teacher =>
      settings.showTeacher &&
          identical(controller.state, _askedFor) &&
          controller.humanLegal.length > 1
      ? _values
      : null;

  void _gameChanged() {
    if (!identical(controller.state, _askedFor)) _forget();
    _ask();
    notifyListeners();
  }

  void _settingsChanged() {
    final guessOn = settings.showGuess;
    if (guessOn && !_guessOn) _loadGuessNet();
    _guessOn = guessOn;
    if (settings.teacherDeals != _deals) {
      _deals = settings.teacherDeals;
      _forget();
      _teacher = null;
    }
    if (!settings.showTeacher) _forget();
    _ask();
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

  /// Drops the question and its answer, and stops the Teacher if it is still
  /// working on it.
  void _forget() {
    if (_teacher case final StoppablePlayer teacher) {
      unawaited(teacher.stop());
    }
    _askedFor = null;
    _question = null;
    _values = null;
  }

  /// Asks the Teacher about your move, once per state, while
  /// [Settings.showTeacher] is on and you have a choice. Never waits for an
  /// earlier question; an answer or a failure of one that is gone is dropped.
  void _ask() {
    final s = controller.state;
    final legal = controller.humanLegal;
    if (!settings.showTeacher || legal.length < 2 || s.turn != _you) return;
    if (identical(s, _askedFor)) return;
    final question = Object();
    _askedFor = s;
    _question = question;
    _values = TeacherValues(legal);
    final teacher = _teacher ??= _makeTeacher(_deals);
    teacher
        .decide(viewFor(s, _you), legal)
        .then(
          (d) {
            if (!identical(_question, question)) return;
            _values = TeacherValues(legal, d);
            notifyListeners();
          },
          onError: (Object e) {
            if (!identical(_question, question)) return;
            debugPrint('Teacher failed: $e');
          },
        );
  }

  @override
  void dispose() {
    _disposed = true;
    controller.removeListener(_gameChanged);
    settings.removeListener(_settingsChanged);
    _forget();
    super.dispose();
  }
}
