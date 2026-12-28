import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

import 'process_player.dart';

/// The commit of Gin Against the House that `house/build.sh` fetches.
const houseCommit = 'dd74715';

/// Where `build.sh` in [folder] leaves the program that plays as the House.
String houseProgram(String folder) => '$folder/source/target/release/bridge';

/// Whether the House has been built in [folder].
bool isHouseBuilt(String folder) => File(houseProgram(folder)).existsSync();

/// How to build the House in [folder], for a shell.
String houseBuildCommand(String folder) =>
    "bash '${'$folder/build.sh'.replaceAll("'", r"'\''")}'";

/// Gin Against the House in a process of its own, for one game.
///
/// Its program, `house/bridge.rs`, reads one JSON request per line and answers
/// each with a move, both in the format of his code.
final class HousePlayer implements OtherBot {
  HousePlayer._(this._program);

  /// Starts the program that was built in [folder]. An answer that takes
  /// longer than [limit] is none.
  static Future<HousePlayer> start(
    String folder, {
    required bool grandmaster,
    required int seed,
    Duration limit = const Duration(seconds: 120),
  }) async => HousePlayer._(
    await LineProcess.start(houseProgram(folder), [
      '$folder/source/models',
      if (grandmaster) 'grandmaster' else 'tournament',
      '$seed',
    ], limit: limit),
  );

  final LineProcess _program;

  /// Its seat; null until it is asked for a move.
  int? _seat;

  /// What the finished hands of this game showed about the opponent.
  final _profile = {
    'handsObserved': 0,
    'totalOppKnocks': 0,
    'sumOppKnockDw': 0,
    'totalOppGins': 0,
    'totalOppTakes': 0,
    'totalOppTurns': 0,
  };

  @override
  String get name => 'house';

  /// Throws a [BotError] unless the answer is one of [legal], in time.
  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    _seat = view.seat;
    // His own matches count the opponent's draws at once, not after the hand.
    final draws = _draws(view.history, 1 - view.seat);
    final question = jsonEncode({
      'view': houseView(view, legal),
      'profile': {
        for (final MapEntry(:key, :value) in _profile.entries)
          key: value + (draws[key] ?? 0),
      },
    });
    final (:line, :json) = await _program.askJson(question);
    final action = houseAction(json, legal);
    if (action == null) {
      throw BotError(
        'The answer is not a legal move',
        question: question,
        answer: line,
      );
    }
    return Decision(action);
  }

  @override
  void handOver(GameState over) {
    final HandResult(:kind, :knocker, :knockerMelds) = over.lastHand!;
    void add(String count, int n) => _profile[count] = _profile[count]! + n;
    // A hand that ended before it was asked was ended by the opponent.
    final opponent = _seat == null ? knocker : 1 - _seat!;
    if (opponent != null) _draws(over.history, opponent).forEach(add);
    if (knocker == null) return;
    add('handsObserved', 1);
    if (knocker != opponent) return;
    add('totalOppKnocks', 1);
    add('sumOppKnockDw', knockerMelds!.deadwoodPoints);
    if (kind == EndKind.gin) add('totalOppGins', 1);
  }

  /// How often [seat] took the open card in [history], and drew at all.
  static Map<String, int> _draws(
    List<({int seat, Action action})> history,
    int seat,
  ) {
    var takes = 0;
    var turns = 0;
    for (final move in history) {
      if (move.seat != seat) continue;
      switch (move.action) {
        case TakeUpcard() || TakeDiscard():
          takes++;
          turns++;
        case DrawStock():
          turns++;
        default:
      }
    }
    return {'totalOppTakes': takes, 'totalOppTurns': turns};
  }

  @override
  Future<void> close() => _program.close();
}

/// His number of [card]: ace to king of spades, hearts, diamonds, clubs, from
/// 0. Our suits are in the reverse order.
int houseNumber(Card card) =>
    (Suit.spades.index - card.suit.index) * 13 + card.rank - 1;

/// The position [view], with the moves [legal], as his code reads it.
Map<String, Object?> houseView(PlayerView view, List<Action> legal) {
  final PlayerView(:seat, :history, :discardPile, :takenThisTurn) = view;
  // At the bottom of the pile unless somebody took it.
  final upcard = history
      .map((move) => move.action)
      .whereType<TakeUpcard>()
      .firstOrNull;
  // The other seat than the dealer's has the first move.
  final starter = history.firstOrNull?.seat ?? seat;
  return {
    'me': seat,
    'hand': [for (final card in view.hand) houseNumber(card)]..sort(),
    'pile': [for (final card in discardPile) houseNumber(card)],
    'up': houseNumber(upcard?.card ?? discardPile.first),
    'stockCount': view.stockCount,
    'phase': switch (view.phase) {
      Phase.upcard => 'first',
      Phase.discard => 'disc',
      // After both have passed there is only the stock.
      _ => legal.length == 1 ? 'forced' : 'draw',
    },
    'taken': takenThisTurn == null ? -1 : houseNumber(takenThisTurn),
    'dealer': 1 - starter,
    'score': [view.scores[seat], view.scores[1 - seat]],
    'knockLimit': mostKnockDeadwood,
    'targetScore': 100,
    'log': [
      for (final (:seat, :action) in history) {'p': seat, ..._logged(action)},
    ],
  };
}

Map<String, Object?> _logged(Action action) => switch (action) {
  PassUpcard() => {'t': 'pass'},
  TakeUpcard(:final card) ||
  TakeDiscard(:final card) => {'t': 'take', 'c': houseNumber(card)},
  DrawStock() => {'t': 'stock'},
  Discard(:final card) => {'t': 'disc', 'c': houseNumber(card), 'knock': false},
  Knock() || Gin() || BigGin() => throw StateError('the hand is over'),
};

/// The move of [legal] that [answer], decoded JSON in his format, means; null
/// if there is none.
Action? houseAction(Object? answer, List<Action> legal) {
  if (answer is! Map<String, Object?>) return null;
  final card = answer['c'];
  bool isMeant(Action action) => switch (answer['t']) {
    'pass' => action is PassUpcard,
    'stock' => action is DrawStock,
    // There is only one card to take.
    'take' => action is TakeUpcard || action is TakeDiscard,
    // For him gin is a knock too.
    'disc' when answer['knock'] == true => switch (action) {
      Knock(:final discard) ||
      Gin(:final discard) => houseNumber(discard) == card,
      _ => false,
    },
    'disc' => action is Discard && houseNumber(action.card) == card,
    _ => false,
  };
  return legal.where(isMeant).firstOrNull;
}
