import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/position_line.dart'
    show neededField, presentField;

/// The question for a move in the position [view], as the other bot gets it.
/// It has what [view] has, so nothing its player may not see.
Map<String, Object?> moveMessage(PlayerView view, List<Action> legal) => {
  'type': 'move',
  'handNo': view.handNo,
  'seat': view.seat,
  'phase': view.phase.name,
  'hand': _texts(view.hand),
  'discardPile': _texts(view.discardPile),
  'stockCount': view.stockCount,
  'scores': view.scores,
  'takenThisTurn': view.takenThisTurn?.toString(),
  'history': [
    for (final (:seat, :action) in view.history) [seat, action.id],
  ],
  'legal': [for (final action in legal) action.id],
};

/// How the hand that ended in [over] went, with both hands if they were shown.
Map<String, Object?> handOverMessage(GameState over) {
  final result = over.lastHand!;
  return {
    'type': 'handOver',
    'handNo': over.handNo,
    'kind': result.kind.name,
    'winner': result.winner,
    'points': result.points,
    'undercut': result.undercut,
    'knocker': result.knocker,
    'knockerMelds': _melds(result.knockerMelds),
    'knockerDeadwood': _texts(result.knockerMelds?.deadwood ?? const []),
    'defenderMelds': _melds(result.defenderMelds),
    'defenderDeadwood': _texts(result.defenderMelds?.deadwood ?? const []),
    'laidOff': _texts(result.laidOff),
    'scores': over.scores,
  };
}

/// The position and the legal moves of a [moveMessage].
///
/// Throws a [FormatException] for anything else.
({PlayerView view, List<Action> legal}) readMoveMessage(
  Map<String, Object?> message,
) {
  Never refuse(String field) =>
      throw FormatException('field "$field" makes no sense');

  // Whatever is wrong with a value is told by the name of its field.
  T read<T>(String field, T Function(Object? value) make) {
    final value = field == 'takenThisTurn'
        ? presentField(message, field)
        : neededField(message, field);
    try {
      return make(value);
    } on FormatException catch (e) {
      throw FormatException('field "$field": ${e.message}', value);
    } on TypeError {
      refuse(field);
    }
  }

  List<Card> cards(Object? texts) => [
    for (final text in texts! as List) Card.parse(text as String),
  ];
  int seatOf(Object? value) => switch (value) {
    0 || 1 => value! as int,
    _ => throw const FormatException('not a seat, 0 or 1'),
  };

  if (read('type', (type) => type) != 'move') refuse('type');
  final view = PlayerView(
    handNo: read('handNo', (n) => n! as int),
    seat: read('seat', seatOf),
    phase: read('phase', (name) => _phases[name] ?? _refusePhase()),
    hand: read('hand', cards),
    discardPile: read('discardPile', cards),
    stockCount: read('stockCount', (n) => n! as int),
    scores: read(
      'scores',
      (scores) => [for (final n in _pair(scores)) n! as int],
    ),
    takenThisTurn: read(
      'takenThisTurn',
      (card) => card == null ? null : Card.parse(card as String),
    ),
    history: read(
      'history',
      (moves) => [
        for (final move in moves! as List)
          if (_pair(move) case [final seat, final id])
            (seat: seatOf(seat), action: actionFromId(id! as String)),
      ],
    ),
  );
  final legal = read(
    'legal',
    (ids) => [for (final id in ids! as List) actionFromId(id as String)],
  );
  if (legal.isEmpty) refuse('legal');
  return (view: view, legal: legal);
}

Never _refusePhase() => throw const FormatException('no phase with a move');

/// The phases in which there is a move to make.
final _phases = {
  for (final phase in [Phase.upcard, Phase.draw, Phase.discard])
    phase.name: phase,
};

List<Object?> _pair(Object? value) => switch (value) {
  [_, _] => value,
  _ => throw FormatException('not two values', value),
};

List<List<String>> _melds(MeldResult? melds) => [
  for (final meld in melds?.melds ?? const <List<Card>>[]) _texts(meld),
];

List<String> _texts(List<Card> cards) => [for (final card in cards) '$card'];
