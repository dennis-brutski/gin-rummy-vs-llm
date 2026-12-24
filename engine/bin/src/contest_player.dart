import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

/// The bot [name] threw a card it may not throw, which loses the whole game in
/// the contest.
final class ContestForfeit implements Exception {
  ContestForfeit(this.name, this.answer);

  final String name;
  final String answer;

  @override
  String toString() => '$name forfeits with "$answer"';
}

/// A bot of the EAAI 2021 gin rummy contest, behind `tool/contest/Bridge.java`.
///
/// Each decision is one line to the bot: the events it has not seen yet and a
/// question (`offer KS` or `turn`), separated by `;`. The answer is one line.
final class ContestPlayer implements Player {
  /// [ask] sends a line and returns the answer.
  ContestPlayer(this.name, this._ask);

  @override
  final String name;
  final Future<String> Function(String line) _ask;

  /// How many moves of this hand's history the bot knows.
  int _told = 0;

  /// Whether the bot was in a hand yet: the opponent can end one before the
  /// bot's first move, and then the bot has not heard of it.
  bool _started = false;

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    final lines = <String>[];
    // Before its first move of a hand, a seat holds the cards it was dealt.
    if (!view.history.any((m) => m.seat == view.seat)) {
      _told = 0;
      // Some bots reset themselves when they hear the scores after a hand.
      if (_started) lines.add('scores ${view.scores.join(' ')}');
      _started = true;
      final starter = view.history.firstOrNull?.seat ?? view.seat;
      lines.add(
        'start ${view.seat} $starter ${view.hand.map(_text).join(' ')}',
      );
    }
    for (final (:seat, :action) in view.history.skip(_told)) {
      final own = seat == view.seat;
      switch (action) {
        case TakeUpcard(:final card) || TakeDiscard(:final card):
          lines.add('draw $seat ${_text(card)}');
        case DrawStock():
          // The engine adds a drawn card at the end of the hand.
          lines.add('draw $seat ${own ? _text(view.hand.last) : '-'}');
        case Discard(:final card) when !own:
          lines.add('discard $seat ${_text(card)}');
        // The bridge already told the bot its own discards; the contest game
        // reports no passes.
        default:
      }
    }
    _told = view.history.length;

    if (view.phase == Phase.discard) {
      return Decision(_turn(await _ask([...lines, 'turn'].join(';')), legal));
    }
    final take = legal
        .where((a) => a is TakeUpcard || a is TakeDiscard)
        .firstOrNull;
    if (take == null) {
      if (lines.isNotEmpty) await _ask(lines.join(';'));
      return const Decision(DrawStock());
    }
    final answer = await _ask(
      [...lines, 'offer ${_text(view.discardPile.last)}'].join(';'),
    );
    return Decision(switch (answer) {
      'yes' => take,
      'no' => legal.firstWhere((a) => a is PassUpcard || a is DrawStock),
      _ => throw StateError('$name answered "$answer"'),
    });
  }

  /// `discard KD`, or `knock KD AC 2C 3C/4H 4S 4D` with the melds.
  Action _turn(String answer, List<Action> legal) {
    final parts = answer.split(' ');
    switch (parts.first) {
      case 'discard' when parts.length == 2:
        final discard = Discard(_card(parts[1]));
        if (!legal.contains(discard)) throw ContestForfeit(name, answer);
        return discard;
      case 'knock' when parts.length > 2:
        final discard = _card(parts[1]);
        if (legal.contains(Gin(discard))) return Gin(discard);
        return Knock(
          discard,
          melds: [
            for (final meld in parts.skip(2).join(' ').split('/'))
              [for (final card in meld.split(' ')) _card(card)],
          ],
        );
      default:
        throw StateError('$name answered "$answer"');
    }
  }
}

const _ranks = 'A23456789TJQK';
const _suits = 'CDHS'; // In [Suit] order.

String _text(Card c) => '${_ranks[c.rank - 1]}${_suits[c.suit.index]}';

Card _card(String text) =>
    Card(_ranks.indexOf(text[0]) + 1, Suit.values[_suits.indexOf(text[1])]);

/// The running Java program of one contest bot.
final class ContestBot {
  ContestBot._(this._process, this._answers);

  /// Starts the class [bot] from [classes], the folder that
  /// `tool/contest/build.sh` filled.
  static Future<ContestBot> start(String classes, String bot) async {
    final process = await Process.start('java', [
      // One thread and a quick start: a game is short.
      '-XX:+UseSerialGC', '-XX:TieredStopAtLevel=1', '-Xmx256m', //
      '-cp', classes, 'ginrummy.Bridge', bot,
    ]);
    unawaited(process.stderr.forEach(stderr.add));
    return ContestBot._(
      process,
      StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      ),
    );
  }

  final Process _process;
  final StreamIterator<String> _answers;

  Future<String> ask(String line) async {
    _process.stdin.writeln(line);
    if (!await _answers.moveNext()) {
      throw StateError('the contest bot stopped; its last question: $line');
    }
    return _answers.current;
  }

  /// Ends a bot that no longer answers.
  void kill() => _process.kill(ProcessSignal.sigkill);

  Future<void> stop() async {
    await _process.stdin.close();
    await _process.exitCode;
  }
}
