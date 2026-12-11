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
          mode: AnswerMode.values.firstWhere(
            (m) => m.wire == wire,
            orElse: () => AnswerMode.jsonReason,
          ),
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

  void _changed() {
    final f = file;
    if (f != null) {
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(
        jsonEncode({
          'show_reasoning_live': _showReasoningLive,
          'mode': _mode.wire,
        }),
      );
    }
    notifyListeners();
  }
}
