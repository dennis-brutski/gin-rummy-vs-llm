// The command of bin/read_opponent.dart.
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:gin_engine/src/opponent_clues.dart';

import 'duration_text.dart';
import 'search_games_command.dart';
import 'worksheet_hand.dart';

const _usage = 'usage: read_opponent GUESSER IN.jsonl OUT.jsonl [JOBS]';

/// Hands dealt by the guess network for the chances of a sheet.
const _deals = 100;

/// Runs the command with [args], writing normal output to [out] and errors to
/// [err]; returns the exit code. The lines keep their order, and the same
/// input gives the same file for any number of jobs.
Future<int> readOpponentCommand(
  List<String> args,
  StringSink out,
  StringSink err,
) => reportingErrors(err, _usage, () async {
  if (args.length != 3 && args.length != 4) {
    throw const FormatException('3 or 4 arguments are needed');
  }
  final [guesser, from, to, ..._] = args;
  final jobs = args.length == 4 ? number(args[3]) : Platform.numberOfProcessors;
  if (jobs == 0) throw const FormatException('at least one job is needed');
  final List<String> lines;
  try {
    lines = File(from).readAsLinesSync();
  } on FileSystemException catch (e) {
    throw StateError('$from: ${e.message}');
  }
  _net(guesser); // Refuses a wrong file before any work.
  final workers = Workers(jobs, _worker(guesser));
  final watch = Stopwatch()..start();
  final written = <String>[];
  try {
    while (written.length < lines.length) {
      final first = written.length;
      final now = lines.skip(first).take(20 * jobs).indexed;
      for (final (:line, :error) in await workers.answers([
        for (final (i, line) in now) (number: first + i + 1, line: line),
      ])) {
        if (error != null) throw StateError('$from $error');
        written.add(line);
      }
      final left = watch.elapsed * (lines.length / written.length - 1);
      out.writeln(
        '${written.length}/${lines.length} hands, '
        '${durationText(watch.elapsed)} so far, '
        'about ${estimateText(left)} left',
      );
    }
  } finally {
    await workers.stop();
  }
  File('$to.part')
    ..writeAsStringSync(written.map((line) => '$line\n').join())
    ..renameSync(to);
  return 0;
});

NetWeights _net(String path) =>
    NetWeights.shared(path, inputs: dealInputs, outputs: dealOutputs);

typedef _Question = ({int number, String line});
typedef _Answer = ({String line, String? error});

/// Apart from the command, so that an isolate gets nothing but the path.
_Answer Function(_Question) _worker(String guesser) => (question) {
  final (:number, :line) = question;
  try {
    final hand = jsonDecode(line) as Map<String, Object?>;
    addOpponent(hand, _net(guesser));
    return (line: jsonEncode(hand), error: null);
  } catch (e) {
    return (line: '', error: 'line $number: $e');
  }
};

/// Adds to every sheet of [hand], a line that `record_worksheets` wrote:
///
/// - `opponent`: for each different card among its throws the card, the clues
///   about it (or `none`), and in how many of 100 hands dealt by [net] it
///   would complete a meld;
/// - `ready`: in how many of them the opponent has at most 10 points;
/// - `really`: the opponent's true `hand`, the cards of `opponent` it `uses`,
///   and whether it is `ready`. No player may see this.
///
/// A `judge` gets its own `opponent` for its throws, and `really` counts
/// those. The hand is played again from its seed. Throws if a move does not
/// fit that deal.
void addOpponent(Map<String, Object?> hand, NetWeights net) {
  final [seed, handNo, seat] = [
    for (final key in ['seed', 'hand', 'seat']) hand[key]! as int,
  ];
  final steps = hand['steps']! as List;
  var s = _dealt(seed, handNo, seat, (hand['scores']! as List).cast());
  void check(Object? recorded, Card dealt) {
    if (recorded != cardCode(dealt)) {
      throw StateError('$recorded is recorded, ${cardCode(dealt)} was dealt');
    }
  }

  for (final (n, step) in steps.indexed) {
    switch ((step as Map).cast<String, Object?>()) {
      case {'saw': ['up', final card]}:
        check(card, s.discardPile.last);
      case {'saw': ['+', final card]}:
        check(card, s.hands[seat].last);
      case {'saw': ['opp', ...final words]}:
        s = apply(s, _action(s, 1 - seat, words.cast()));
      case {'do': final List words}:
        if (step['sheet'] case final Map<String, Object?> sheet) {
          final random = ((seed * 1000 + handNo) * 2 + seat) * 1000 + n;
          _addTo(sheet, s, net, random);
        }
        s = apply(s, _action(s, seat, words.cast()));
      default:
        throw FormatException('step $n is none of record_worksheets');
    }
  }
}

/// Hand [handNo] of the game with [seed], as it was dealt.
GameState _dealt(int seed, int handNo, int seat, List<int> scores) {
  final bySeat = seat == 0 ? scores : scores.reversed.toList();
  return nextHand(
    GameState.debug(
      seed: seed,
      handNo: handNo - 1,
      dealer: handNo.isOdd ? 0 : 1, // Seat 1 deals the first hand.
      turn: 0,
      phase: Phase.handOver,
      hands: const [[], []],
      stock: const [],
      discardPile: const [],
      scores: bySeat,
      handsWon: const [0, 0],
      history: const [],
      takenThisTurn: null,
      lastHand: null,
      finalScores: null,
    ),
  );
}

/// The legal action of [seat] that `WorksheetHand` writes as [words].
Action _action(GameState s, int seat, List<String> words) {
  if (s.turn == seat) {
    for (final action in legalActions(s)) {
      if (moveWords(action).join(' ') == words.join(' ')) return action;
    }
  }
  throw StateError('"${words.join(' ')}" is not legal for seat $seat');
}

void _addTo(
  Map<String, Object?> sheet,
  GameState s,
  NetWeights net,
  int random,
) {
  final seen = SeatKnowledge.of(viewFor(s, s.turn));
  if ((sheet['hand']! as List).join() !=
      bitsToCards(seen.hand).map(cardCode).join()) {
    throw StateError('the hand of a sheet is not the one dealt');
  }
  final dealer = ViewDealer(seen, net, seed: random);
  final hands = [for (var n = 0; n < _deals; n++) dealer.deal(n).hand];
  final useful = hands.map(completingCards).toList();
  final real = cardsToBits(s.hands[1 - s.turn]);

  /// The lines about the cards thrown by the moves of [of], a sheet or judge.
  List<List<String>> lines(Map<String, Object?> of) {
    final thrown = {
      for (final move in of['moves']! as List)
        for (final card in bitsToCards(seen.hand))
          if ((move as List).last == cardCode(card)) card,
    };
    return [
      for (final card in thrown)
        [
          cardCode(card),
          for (final (:clue, card: about) in cluesAbout(seen, card)) ...[
            clue.name,
            cardCode(about),
          ],
          if (cluesAbout(seen, card).isEmpty) 'none',
          '${useful.where((u) => u & cardToBit(card) != 0).length * 100 ~/ _deals}',
        ],
    ];
  }

  final judge = sheet['judge'] as Map<String, Object?>?;
  judge?['opponent'] = lines(judge);
  sheet['opponent'] = lines(sheet);
  sheet['ready'] =
      hands.where((hand) => deadwoodOf(hand) <= 10).length * 100 ~/ _deals;
  sheet['really'] = {
    'hand': [for (final card in bitsToCards(real)) cardCode(card)],
    'uses': [
      for (final [card, ...] in (judge ?? sheet)['opponent']! as List)
        if (bitsToCards(completingCards(real)).map(cardCode).contains(card))
          card,
    ],
    'ready': deadwoodOf(real) <= 10,
  };
}
