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
    this._megaMoves = false,
    this.file,
  });

  /// Reads [file]; defaults when it is missing or damaged. Saves to it.
  factory Settings.load(File file) {
    try {
      if (file.existsSync()) {
        final json = jsonDecode(file.readAsStringSync()) as Map;
        final wire = json['mode'];
        return Settings(
          showReasoningLive: json['show_reasoning_live'] == true,
          showTakenCards: json['show_taken_cards'] == true,
          mode: AnswerMode.values.firstWhere(
            (m) => m.wire == wire,
            orElse: () => AnswerMode.jsonReason,
          ),
          showGuess: json['show_guess'] == true,
          showNeuralMoves: json['show_neural_moves'] == true,
          megaMoves: json['mega_moves'] == true,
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
  bool _megaMoves;

  /// Show the LLM's reason on the table during the hand.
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

  /// Debug: show next to each card of the player's hand how likely the
  /// opponent's guessing network thinks the player holds it.
  bool get showGuess => _showGuess;
  set showGuess(bool v) {
    _showGuess = v;
    _changed();
  }

  /// Debug: show on the player's moves how likely the Neural bot is to choose
  /// each and then, once the bot of [megaMoves] is done, the chance to win
  /// after the best ones; the bot's move is marked.
  bool get showNeuralMoves => _showNeuralMoves;
  set showNeuralMoves(bool v) {
    _showNeuralMoves = v;
    _changed();
  }

  /// Whether the Mega bot thinks about the moves for [showNeuralMoves], and not
  /// the faster Thinking Neural bot.
  bool get megaMoves => _megaMoves;
  set megaMoves(bool v) {
    _megaMoves = v;
    _changed();
  }

  void _changed() {
    final f = file;
    if (f != null) {
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(
        jsonEncode({
          'show_reasoning_live': _showReasoningLive,
          'show_taken_cards': _showTakenCards,
          'mode': _mode.wire,
          'show_guess': _showGuess,
          'show_neural_moves': _showNeuralMoves,
          'mega_moves': _megaMoves,
        }),
      );
    }
    notifyListeners();
  }
}
