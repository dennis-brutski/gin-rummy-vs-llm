import 'dart:convert';

import 'client.dart';
import 'prompt.dart';

/// The result of [parseReply].
sealed class Parsed {
  const Parsed();
}

/// A reply that names a legal move.
final class ParsedAction extends Parsed {
  const ParsedAction(this.id, this.reason);

  /// The legal action id, exactly as given in the legal ids.
  final String id;
  final String? reason;
}

/// A reply that was not accepted; [message] says why.
final class ParseError extends Parsed {
  const ParseError(this.message);

  final String message;
}

/// Reads [reply] as an answer in [mode] and matches it against [legalIds].
///
/// The move must equal a legal id after trimming and lower-casing; nothing
/// else is accepted.
Parsed parseReply(LlmReply reply, AnswerMode mode, List<String> legalIds) {
  if (mode == AnswerMode.score) {
    final action = reply.action;
    if (action == null) return const ParseError('the reply chose no move');
    return _match(action, null, legalIds);
  }
  final text = _jsonObjectText(reply.raw);
  if (text == null) return const ParseError('the reply was not valid JSON');
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    return const ParseError('the reply was not valid JSON');
  }
  if (decoded is! Map<String, Object?>) {
    return const ParseError('the reply was not valid JSON');
  }
  final action = decoded['action'];
  if (action is! String) {
    return const ParseError('the reply has no "action" text');
  }
  final reason = decoded['reason'];
  return _match(action, reason is String ? reason : null, legalIds);
}

Parsed _match(String move, String? reason, List<String> legalIds) {
  final wanted = _norm(move);
  for (final id in legalIds) {
    if (_norm(id) == wanted) return ParsedAction(id, reason);
  }
  return ParseError('"$move" is not a legal move');
}

String _norm(String s) => s.trim().toLowerCase();

/// The text from the first `{` to its matching `}`, or null.
String? _jsonObjectText(String raw) {
  final start = raw.indexOf('{');
  if (start < 0) return null;
  var depth = 0;
  var inString = false;
  var escaped = false;
  for (var i = start; i < raw.length; i++) {
    final c = raw[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (c == r'\') {
        escaped = true;
      } else if (c == '"') {
        inString = false;
      }
    } else if (c == '"') {
      inString = true;
    } else if (c == '{') {
      depth++;
    } else if (c == '}') {
      depth--;
      if (depth == 0) return raw.substring(start, i + 1);
    }
  }
  return null;
}
