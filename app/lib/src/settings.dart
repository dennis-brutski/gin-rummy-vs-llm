import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:gin_llm/gin_llm.dart';

/// The user's choices, saved to [file] (`settings.json` in the documents
/// folder) on every change. Written synchronously: it is a few bytes.
class Settings extends ChangeNotifier {
  Settings({
    this._showReasoningLive = false,
    this._showTakenCards = false,
    this._mode = AnswerMode.jsonReason,
    this._showGuess = false,
    this._showNeuralMoves = false,
    this._level3Moves = false,
    this._reviewHands = true,
    this.file,
  });

  /// Reads [file]; defaults when it is missing or damaged. Saves to it.
  factory Settings.load(File file) {
    try {
      if (file.existsSync()) {
        final json = jsonDecode(file.readAsStringSync()) as Map;
        final wire = json['mode'];
        return Settings(
          showTakenCards: json['show_taken_cards'] == true,
          mode: AnswerMode.values.firstWhere(
            (m) => m.wire == wire,
            orElse: () => AnswerMode.jsonReason,
          ),
          showGuess: json['show_guess'] == true,
          showNeuralMoves: json['show_neural_moves'] == true,
          level3Moves: json['level3_moves'] == true,
          reviewHands: json['review_hands'] != false,
          file: file,
        );
      }
    } on Object {
      // Damaged: start from the defaults.
    }
    return Settings(file: file);
  }

  /// Where the settings are saved; null keeps them in memory.
  final File? file;

  bool _showReasoningLive;
  bool _showTakenCards;
  AnswerMode _mode;
  bool _showGuess;
  bool _showNeuralMoves;
  bool _level3Moves;
  bool _reviewHands;

  /// Show the LLM's reason on the table during the hand. Not saved: its switch
  /// is disabled until a model gives reasons worth showing.
  bool get showReasoningLive => _showReasoningLive;
  set showReasoningLive(bool v) {
    _showReasoningLive = v;
    _changed();
  }

  /// Show on the play table which cards the opponent took from the discard pile
  /// in this hand.
  bool get showTakenCards => _showTakenCards;
  set showTakenCards(bool v) {
    _showTakenCards = v;
    _changed();
  }

  /// How the LLM answers: with a reason or the action only.
  AnswerMode get mode => _mode;
  set mode(AnswerMode v) {
    _mode = v;
    _changed();
  }

  /// Coach: show next to each card of the player's hand how likely the
  /// opponent's guessing network thinks the player holds it.
  bool get showGuess => _showGuess;
  set showGuess(bool v) {
    _showGuess = v;
    _changed();
  }

  /// Coach: show on the player's moves how likely the Level 1 bot is to choose
  /// each and then, once the bot of [level3Moves] is done, the chance to win
  /// after the best ones; the bot's move is marked.
  bool get showNeuralMoves => _showNeuralMoves;
  set showNeuralMoves(bool v) {
    _showNeuralMoves = v;
    _changed();
  }

  /// Whether the Level 3 bot thinks about the moves for [showNeuralMoves], and not
  /// the faster Level 2 bot.
  bool get level3Moves => _level3Moves;
  set level3Moves(bool v) {
    _level3Moves = v;
    _changed();
  }

  /// Coach: work out after each hand how much the cards and the player's moves
  /// changed the chance to win.
  bool get reviewHands => _reviewHands;
  set reviewHands(bool v) {
    _reviewHands = v;
    _changed();
  }

  void _changed() {
    final f = file;
    if (f != null) {
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(
        jsonEncode({
          'show_taken_cards': _showTakenCards,
          'mode': _mode.wire,
          'show_guess': _showGuess,
          'show_neural_moves': _showNeuralMoves,
          'level3_moves': _level3Moves,
          'review_hands': _reviewHands,
        }),
      );
    }
    notifyListeners();
  }
}
