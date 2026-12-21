import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:gin_llm/gin_llm.dart';

/// The user's choices, saved to [file] (`settings.json` in the documents
/// folder) on every change. Written synchronously: it is a few bytes.
class Settings extends ChangeNotifier {
  Settings({
    this._showReasoningLive = false,
    this._mode = AnswerMode.jsonReason,
    this._showGuess = false,
    this._showTeacher = false,
    int teacherDeals = 160,
    this.file,
  }) : _teacherDeals = _deals(teacherDeals);

  /// The deals the Teacher's values may use; anything else is the default.
  static const teacherDealChoices = [160, 640];

  static int _deals(Object? v) =>
      teacherDealChoices.contains(v) ? v! as int : teacherDealChoices.first;

  /// Reads [file]; defaults when it is missing or damaged. Saves to it.
  factory Settings.load(File file) {
    try {
      if (file.existsSync()) {
        final json = jsonDecode(file.readAsStringSync()) as Map;
        final wire = json['mode'];
        return Settings(
          showReasoningLive: json['show_reasoning_live'] == true,
          mode: AnswerMode.values.firstWhere(
            (m) => m.wire == wire,
            orElse: () => AnswerMode.jsonReason,
          ),
          showGuess: json['show_guess'] == true,
          showTeacher: json['show_teacher'] == true,
          teacherDeals: _deals(json['teacher_deals']),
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
  AnswerMode _mode;
  bool _showGuess;
  bool _showTeacher;
  int _teacherDeals;

  /// Show the LLM's reason on the table during the hand.
  bool get showReasoningLive => _showReasoningLive;
  set showReasoningLive(bool v) {
    _showReasoningLive = v;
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

  /// Debug: show on each of the player's moves the points the Teacher
  /// expects for it, and mark the move it would play.
  bool get showTeacher => _showTeacher;
  set showTeacher(bool v) {
    _showTeacher = v;
    _changed();
  }

  /// How many deals the Teacher behind [showTeacher] imagines: one of
  /// [teacherDealChoices]; anything else sets the default.
  int get teacherDeals => _teacherDeals;
  set teacherDeals(int v) {
    _teacherDeals = _deals(v);
    _changed();
  }

  void _changed() {
    final f = file;
    if (f != null) {
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(
        jsonEncode({
          'show_reasoning_live': _showReasoningLive,
          'mode': _mode.wire,
          'show_guess': _showGuess,
          'show_teacher': _showTeacher,
          'teacher_deals': _teacherDeals,
        }),
      );
    }
    notifyListeners();
  }
}
