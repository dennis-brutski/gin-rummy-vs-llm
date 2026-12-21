import 'package:gin_engine/gin_engine.dart';

/// [value] in points with a sign and one decimal: `+4.2`, `−1.8`, `0.0`.
String teacherValueText(double value) {
  final text = value.abs().toStringAsFixed(1);
  if (text == '0.0') return text;
  return '${value < 0 ? '−' : '+'}$text';
}

/// What a move shows of the Teacher's view: its [value] in points (null
/// until the Teacher is done) and whether it is the move the Teacher would
/// play ([best]).
final class TeacherChip {
  const TeacherChip(this.value, {this.best = false});

  final double? value;
  final bool best;

  /// The chip's text: the value, or `…` while the Teacher thinks.
  String get text {
    final v = value;
    return v == null ? '…' : teacherValueText(v);
  }

  /// What a screen reader adds to the move's value.
  String get semantics => "Teacher $text${best ? ", Teacher's move" : ''}";
}

/// The Teacher's values of your [legal] moves, placed where each move is
/// made: the stock, the discard pile, a card of your hand or a button.
/// Without [decision] the Teacher is still thinking: every place shows `…`.
final class TeacherValues {
  TeacherValues(this.legal, [this.decision]);

  final List<Action> legal;

  /// The Teacher's answer: `meta['values']` by action id, and its move.
  final Decision? decision;

  bool get ready => decision != null;

  /// The chip of [a] when it is legal.
  TeacherChip? _chip(Action a) {
    if (!legal.any((l) => l.id == a.id)) return null;
    final d = decision;
    if (d == null) return const TeacherChip(null);
    final values = d.meta['values'];
    final value = values is Map ? values[a.id] : null;
    return TeacherChip(
      value is num ? value.toDouble() : null,
      best: d.action.id == a.id,
    );
  }

  /// Drawing from the stock, or passing the upcard.
  TeacherChip? get stock {
    for (final a in legal) {
      if (a is DrawStock || a is PassUpcard) return _chip(a);
    }
    return null;
  }

  /// Taking the top of the discard pile, or the upcard.
  TeacherChip? get pile {
    for (final a in legal) {
      if (a is TakeDiscard || a is TakeUpcard) return _chip(a);
    }
    return null;
  }

  /// Discarding [card]; marked also when the Teacher would knock or go gin
  /// with it.
  TeacherChip? card(Card card) {
    final chip = _chip(Discard(card));
    if (chip == null || chip.best) return chip;
    final best = switch (decision?.action) {
      Knock(:final discard) || Gin(:final discard) => discard == card,
      _ => false,
    };
    return best ? TeacherChip(chip.value, best: true) : chip;
  }

  /// A knock, gin or big gin on its button; null for any other move.
  TeacherChip? button(Action a) => switch (a) {
    Knock() || Gin() || BigGin() => _chip(a),
    _ => null,
  };
}
