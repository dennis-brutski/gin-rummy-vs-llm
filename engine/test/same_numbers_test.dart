// Pins what the networks see, the deals and guesses they give and the moves of
// the bots that use what a seat knows. The shipped weights and the strength of
// the bots depend on every one of these numbers: a change here needs a reason
// other than tidier code.
import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

import 'look_ahead/nets.dart';

typedef _Position = ({String name, GameState state, List<Action> legal});

/// Positions of games of random moves, so that no bot decides what they are.
List<_Position> _positions() {
  final all = <_Position>[];
  for (var seed = 1; seed <= 6; seed++) {
    final random = Random(seed);
    var s = newGame(seed);
    while (s.handNo <= 2 && s.phase != Phase.gameOver) {
      final legal = legalActions(s);
      final move = s.history.length;
      // The first moves, where the upcard is decided, and some later ones.
      if (move < 4 || (move + seed) % 7 == 0) {
        all.add((name: '$seed/${s.handNo}/$move', state: s, legal: legal));
      }
      // Few knocks, so that the hands get long.
      final moves = legal.where((a) => a is! Knock).toList();
      s = apply(s, moves[random.nextInt(moves.length)]);
      if (s.phase == Phase.handOver) s = nextHand(s);
    }
  }
  // Every third, to save time.
  return [for (var i = 0; i < all.length; i += 3) all[i]];
}

/// A checksum (FNV-1a) over the exact [numbers].
String _sum(Iterable<num> numbers) {
  var hash = 0xcbf29ce484222325;
  final data = ByteData(8);
  for (final n in numbers) {
    n is int ? data.setInt64(0, n) : data.setFloat64(0, n as double);
    for (var i = 0; i < 8; i++) {
      hash = (hash ^ data.getUint8(i)) * 0x100000001b3;
    }
  }
  return (hash >>> 32).toRadixString(16).padLeft(8, '0');
}

final _guessing = randomNet(guessInputs, guessOutputs, 11);
final _playing = randomNet(netInputs, netOutputs, 12);

/// Random weights, large for the cards dealt so far and how many are left:
/// each of these inputs decides which card comes next.
final _dealing = fixedNet(dealInputs, dealOutputs, const {}, () {
  final random = Random(13);
  return {
    for (var o = 0; o < dealOutputs; o++)
      for (var i = 0; i < dealInputs; i++)
        (o, i): (random.nextDouble() - .5) * (i < guessInputs ? 1 : 8),
  };
}());

/// Deal number [n] of the dealing network for the player of [view].
ImaginedDeal _deal(PlayerView view, int seed, int n) =>
    ViewDealer(SeatKnowledge.of(view), _dealing, seed: seed).deal(n);

/// The chances of [guessChances], in deck order.
Iterable<double> _guess(PlayerView view, int handSize) =>
    guessChances(view, _guessing, handSize: handSize).values;

Future<String> _numbersOf(_Position p) async {
  final (name: _, state: s, :legal) = p;
  final view = viewFor(s, s.turn);
  // The other seat too: the app shows its guess of the hand that is to act.
  final other = viewFor(s, 1 - s.turn);
  Future<String> move(Player player) async =>
      (await player.decide(view, legal)).action.id;
  return [
    _sum(netFeatures(view, legal)),
    _sum(guessFeatures(SeatKnowledge.of(view))),
    _sum(guessFeatures(SeatKnowledge.of(other))),
    _sum(_guess(view, 10)),
    _sum(_guess(other, s.hands[s.turn].length)),
    _sum([
      for (var n = 0; n < 8; n++)
        if (_deal(view, 5, n) case (:final hand, :final stock)) ...[
          hand,
          ...stock,
        ],
    ]),
    await move(CarefulPlayer()),
    await move(CarefulPlayer(readsOpponent: false)),
    await move(TeacherPlayer(seed: 3, deals: 8, margin: 0)),
    await move(
      NetSearchPlayer(
        net: _playing,
        dealing: _dealing,
        seed: 4,
        deals: 4,
        mostDeals: 8,
      ),
    ),
  ].join(' | ');
}

/// By seed/hand/moves made: checksums of the inputs of the move network and, for
/// the seat to act and the other one, of the guessing network; of the guesses
/// of both; of 8 deals of the dealing network, which has the same inputs and the
/// cards dealt so far; then the moves of Careful, Careful without reading the
/// opponent, the Teacher and the Thinking Neural bot.
const _pinned = {
  '1/1/0': 'abfdae1d | c70e84e7 | 41b93453 | 73a0b658 | 1a9361b6 | 48234479 | pass | pass | take upcard 6♠ | pass',
  '1/1/3': '4270b034 | c0d770de | 23a53771 | 31b1e302 | 2c394352 | 2d173458 | discard K♣ | discard K♣ | discard A♦ | discard A♦',
  '1/1/20': '419dde0e | 55d54e7b | 967a32da | 3380fb80 | 27793450 | dcd2c6b7 | draw stock | draw stock | draw stock | take discard 8♥',
  '1/1/41': '367c1590 | 4d6238e0 | ee8cc7f6 | fe0948c4 | 39fe282f | 6c19ee34 | discard Q♦ | discard Q♦ | discard 2♦ | discard Q♦',
  '1/1/62': '50f6d3e2 | 76ecdb4d | 238c46d6 | 99e73367 | 2493e7d4 | 8ae5fe73 | draw stock | draw stock | draw stock | take discard Q♦',
  '1/1/83': '198098e7 | a60d5eb1 | c910a711 | 6567e05a | fe15de14 | 4d416b9a | discard 10♣ | discard K♦ | discard K♦ | discard 10♣',
  '1/1/104': '46905627 | 21bfed64 | ca78f381 | 945482f0 | 3518465e | 8ad82d17 | draw stock | draw stock | draw stock | take discard Q♦',
  '1/2/1': 'd73c39ea | f8d70494 | d26f4f36 | bb248eb9 | 08ab95d1 | e20bddcc | pass | pass | pass | take upcard 5♥',
  '1/2/6': '0409bbea | b77741ef | 55328d48 | 91ef6f9e | dccf41ec | 3ba51f4b | draw stock | draw stock | draw stock | draw stock',
  '1/2/27': 'f95dcffb | b966a243 | 6ed8e3d7 | 4c497edc | 4e542c22 | 69902cd8 | discard 10♠ | discard 10♠ | discard 10♠ | discard Q♥',
  '1/2/48': 'a07c0964 | 282b4f3f | fad67077 | 232416a7 | a4d2514f | e3c1fc5e | take discard K♠ | take discard K♠ | draw stock | draw stock',
  '1/2/69': 'dd0a659a | 56ac5e7c | 171f0f9e | 46abad98 | 816e7afc | de7042ab | discard Q♦ | discard K♠ | discard 5♠ | discard 4♦',
  '1/2/90': '717441e3 | 8ef1d0ad | c704ad96 | 6f47452e | 24c5d3ad | dec44fed | take discard 10♥ | take discard 10♥ | take discard 10♥ | draw stock',
  '1/2/111': '397557bb | a4fe62a5 | 97c5bcb1 | 89ca8e4d | 9a9ee82d | 4b2cb86d | discard 6♣ | discard 6♣ | knock, discarding 6♣ | knock, discarding 6♣',
  '2/1/0': 'a242ec44 | 2308f576 | f75d9d7a | c922f52a | 745e3e49 | 4e00f41a | pass | pass | pass | pass',
  '2/1/3': 'c54274bc | fc91253e | 3666093d | ea2f09b3 | eea3e7a4 | 729ee79b | discard 10♥ | discard 10♥ | discard 10♥ | discard 10♥',
  '2/1/19': '2805b595 | e55a5390 | 298c3426 | 970ebbab | 19bf55bd | 7f56250c | discard Q♥ | discard Q♣ | discard 3♠ | discard 4♥',
  '2/1/40': '4d260776 | 223747b4 | 139f4f08 | 52d28253 | e529ec2f | 945f1e26 | draw stock | draw stock | take discard A♥ | take discard A♥',
  '2/1/61': 'f25b0a95 | c704413b | ed3b7441 | cdb6ad99 | 354774db | 7410ed58 | discard J♦ | discard Q♦ | discard 3♦ | discard 4♦',
  '2/1/82': '4036f249 | ddbf4e15 | db98a8d1 | f539ffc6 | 71894779 | e1a5397e | draw stock | draw stock | draw stock | draw stock',
  '2/1/103': '79ef2e80 | 220aa251 | f5ec1bf7 | 0483c981 | bb5f37cd | 9b3dbf52 | discard 10♦ | discard K♣ | discard K♣ | discard 10♦',
  '2/2/2': '576ccba1 | b4387b0c | 664fc8f3 | 5dbbcbb4 | a7d79ca6 | 4183585d | draw stock | draw stock | take discard 3♦ | take discard 3♦',
  '2/2/12': '4ce6bd4b | e41365a8 | b011d6d9 | f25618e7 | 1a4a6523 | 24de4e6c | draw stock | draw stock | take discard 7♦ | take discard 7♦',
  '2/2/33': '42b7cd53 | e723069f | f340bd7c | 6773bd22 | 7a83e988 | eb867b6a | discard 10♣ | discard K♦ | discard 10♣ | discard 10♣',
  '2/2/54': 'd6dbe33f | c3b29628 | 18c1b618 | 4d7d56b2 | 3e6daf78 | 43f6d4a7 | draw stock | draw stock | take discard K♠ | take discard K♠',
  '2/2/75': 'dea869f3 | 1bcf8b27 | c2ad2bea | 64b2f952 | 3823fc7d | e9e57a2f | discard 8♠ | discard 8♠ | discard 8♠ | discard 4♦',
  '2/2/96': '838ba221 | 889d3714 | 34792c31 | 15470cae | 1559e1e4 | ec73b9c2 | draw stock | draw stock | draw stock | take discard 5♠',
  '3/1/1': '34e47be6 | f9c833c9 | 02d4e7e8 | b5910318 | 22d9fb31 | e8301170 | pass | pass | take upcard 10♥ | pass',
  '3/1/4': '2bb64c85 | 93dd9ef8 | 35228c19 | c04abc1b | b0c7a7b9 | 4bbaeb44 | draw stock | draw stock | take discard 7♦ | take discard 7♦',
  '3/1/25': '66425071 | f335eb9c | 8b67aa4f | 0a9a960e | debb2f11 | 9efee74a | discard Q♠ | discard Q♠ | discard 3♥ | discard 2♥',
  '3/1/46': 'fe2bcdca | 2e4dfeea | 88eb40df | f7c232fc | 2adcb70f | b5b04c66 | draw stock | draw stock | take discard 7♥ | draw stock',
  '3/1/67': 'a3b840af | 6a71f935 | 3ef60602 | 79e271bb | 535fb694 | ce1ed4da | discard Q♦ | discard Q♦ | discard 10♦ | discard 3♣',
  '3/1/88': '96e79ff0 | 2b05a841 | 9da4a448 | 77abef76 | c0fa6d76 | 19b96585 | take discard Q♣ | take discard Q♣ | take discard Q♣ | take discard Q♣',
  '3/2/0': '31536ebe | 29c2f5f2 | e42071be | 4433c2e0 | dfcfd5b6 | 1075fc5a | pass | pass | pass | pass',
  '3/2/3': 'a2f41875 | aba887cc | 3967e144 | 45fc192a | 90c86aa4 | cb6da9c1 | discard 10♠ | discard 10♠ | discard A♦ | discard 10♠',
  '3/2/18': '328e9365 | fb64f1e5 | 3743078c | ee8e5c76 | 0d2a7d32 | 64b01cbc | draw stock | draw stock | take discard 7♥ | draw stock',
  '3/2/39': 'd0294de9 | 2859a830 | d92d637d | 21661454 | b67b3190 | 6e24881f | discard 9♣ | discard 9♣ | discard A♦ | discard 6♦',
  '3/2/60': '66bf7f28 | 112b8078 | 5e10d1be | 28d82ba7 | 9b414e6c | a698af8f | take discard 7♣ | take discard 7♣ | take discard 7♣ | take discard 7♣',
  '3/2/81': '1d324227 | 31f0078f | e88f7597 | df60f2b7 | e006ffc8 | db4e40e8 | discard 10♦ | discard 10♦ | discard 6♣ | discard J♠',
  '3/2/102': '3f40ded9 | 33504929 | 41be7491 | cf499059 | b4d4c603 | 38d240ba | draw stock | draw stock | draw stock | draw stock',
  '3/2/123': 'f2c85562 | a8d6eb82 | 9afbfaec | 0ec34fb2 | c7b96fe2 | 903e2d2d | discard Q♥ | discard Q♥ | discard Q♥ | discard 10♦',
  '4/1/0': '022ad04f | 888bb6c5 | 4a5ec711 | 1c400945 | 855771c4 | f4901676 | pass | pass | pass | pass',
  '4/1/3': '1bf1c222 | 3b901861 | 377496b4 | ac475695 | 5df61a48 | d7b4be55 | discard 9♣ | discard 9♣ | discard 6♦ | discard K♥',
  '4/1/24': '5bab28f6 | a0193406 | 5ef44121 | dcb3af25 | 6fc81c60 | 5f7c3e1d | draw stock | draw stock | take discard K♥ | take discard K♥',
  '4/1/45': '9ee6495b | 0aa98b6f | 72f0027a | 2c950f58 | 10167f3e | 664b1f16 | discard Q♥ | discard K♥ | discard K♥ | discard 8♠',
  '4/1/66': '165c8fb5 | 03e999a4 | 45a9f871 | 68f3023e | bb301a83 | d02b406b | draw stock | draw stock | take discard J♦ | take discard J♦',
  '4/1/87': 'db63b6cd | f7792587 | 22f12106 | 3e6938dc | 04745468 | 14184a96 | discard J♦ | discard K♣ | discard K♣ | discard 10♦',
  '4/2/2': 'db839067 | a6ec60a7 | 1300880d | 29261d5e | 05d454fc | 5f683243 | draw stock | draw stock | draw stock | draw stock',
  '4/2/17': 'bd4065fc | ae1a4d7a | 0d48aea9 | db8f9de0 | 59a4ad32 | d8b61ce7 | discard K♥ | discard Q♦ | discard K♦ | discard K♥',
  '4/2/38': '80cbd668 | 6142fc54 | f8ec948c | 51e37013 | fa2c8d7d | b022c2e9 | draw stock | draw stock | draw stock | draw stock',
  '4/2/59': '72e157ec | ef30ab10 | 2b9671ca | 37163ab7 | 693096a7 | 2dcc3289 | discard J♣ | discard K♥ | discard 9♠ | discard J♠',
  '4/2/80': 'a76c716a | 5bb88900 | 74bc1d15 | 212fd19e | 6cc81d6c | 10495184 | draw stock | draw stock | take discard 9♣ | draw stock',
  '4/2/101': '0f54ea05 | cc3c7270 | fbe5ffeb | 54143f4a | d2bbeda4 | 576f6db9 | discard J♦ | discard J♣ | discard J♣ | discard 4♦',
  '4/2/122': '02f54b86 | ca79c76d | fb1a1490 | 4170a08d | 47e53554 | 2cd0bae1 | draw stock | draw stock | draw stock | draw stock',
  '4/2/143': 'e00c88cc | 53a94b2a | e3b598a7 | efa30044 | 0231b3e5 | c66bb9e6 | discard 10♣ | discard 10♣ | discard 10♣ | discard 3♣',
  '5/1/2': 'f44845dd | 628379c2 | 3e9ed342 | 386292e4 | acb8f897 | dbebdea8 | draw stock | draw stock | take discard 10♦ | draw stock',
  '5/1/16': '7d1d589a | ae68680b | 9c13fc4d | b73d2c83 | 40cf4e24 | 6028dcfb | draw stock | draw stock | draw stock | draw stock',
  '5/1/37': '85a9c2ea | fcaa37f9 | 28ebb2a7 | 3707cc8b | fe9af9ca | 01f059b3 | discard J♣ | discard K♥ | discard A♥ | discard 5♠',
  '5/1/58': '56cfa037 | 498873f3 | 6ede5ac8 | 9cfa5866 | 3666347e | b2b67782 | take discard 2♣ | take discard 2♣ | take discard 2♣ | take discard 2♣',
  '5/1/79': 'cabbbccf | 225afaea | 6bb8bbc8 | b171891d | 2dfe25c0 | 2007d7fb | discard 10♥ | discard 10♣ | knock, discarding 10♥ | knock, discarding 10♣',
  '5/2/0': 'd59904a3 | 49e57dda | 17507d4d | 7e8ce9f6 | 2f06b822 | 7ae7a138 | pass | pass | pass | take upcard 6♦',
  '5/2/3': '7eb50422 | e32c6209 | 08d0c670 | f85600d7 | fc7f6085 | 3f19630b | discard 7♥ | discard 7♥ | discard 7♥ | knock, discarding 7♥',
  '5/2/23': 'f56b4a96 | 216fd4a6 | 447ac408 | 44a2c609 | 5b1400b2 | e2bf7971 | discard K♣ | discard K♣ | discard 8♠ | discard 10♣',
  '5/2/44': '42cc45d1 | 2ec26682 | fdf2a0cb | 0c6b7101 | 502189de | b9de01ca | draw stock | draw stock | draw stock | take discard Q♥',
  '5/2/65': '3a0915a7 | cff96d5f | dcd98daf | c21e6a16 | 0c89840b | e570ee03 | discard K♣ | discard K♣ | discard J♣ | discard 3♠',
  '5/2/86': '992c55f9 | ef777f90 | 65c5d5f7 | 7ba233bd | 65398646 | 04ee46f2 | draw stock | draw stock | draw stock | take discard K♠',
  '5/2/107': '09bd9928 | 83e5a6d0 | 79fb3a6f | 8242ce02 | e8503509 | 62e32abd | discard J♦ | discard J♦ | discard J♦ | discard 7♦',
  '6/1/2': 'd90078b7 | 94428559 | 0103750a | da0bd1fc | a7a24b45 | 48207ea4 | draw stock | draw stock | draw stock | draw stock',
  '6/1/15': '8c14d105 | d39a0217 | 0f1ab214 | 112fa290 | 0ae5de01 | c0283523 | discard Q♥ | discard Q♥ | discard J♠ | discard 2♠',
  '6/1/36': 'd9e64ccc | e4d863f0 | 30407269 | f6be3fdd | 82b519a4 | b8cfadef | draw stock | draw stock | draw stock | take discard A♦',
  '6/1/57': '8b9a57d5 | 8316e080 | 24070ba8 | 1a895c28 | 745f75f2 | 510dbf3a | discard Q♣ | discard K♠ | discard A♣ | discard 8♠',
  '6/1/78': '5f94aa6e | b67b6ec7 | eee0a440 | ab872a47 | 35d2f9c4 | 262ef487 | draw stock | draw stock | draw stock | take discard 10♣',
  '6/1/99': '91501b55 | 26732750 | 1bb85772 | 57348de3 | 6cfc751b | ca0f071c | discard Q♦ | discard Q♦ | discard Q♦ | discard J♥',
  '6/2/0': '151330f8 | 6d354676 | 87fe2908 | be730dfd | cbe44008 | 0a2a630c | pass | pass | pass | pass',
  '6/2/3': '2ef5ff37 | fa903a3f | d5fd62f6 | b9597e5f | 0343bb56 | b8ef873f | take discard 9♥ | take discard 9♥ | take discard 9♥ | take discard 9♥',
  '6/2/22': '49561b26 | e12f3c98 | 0050fad2 | 04a4d00f | 4ac0da5a | 02b5a7e7 | discard K♦ | discard K♦ | discard K♦ | discard 3♦',
  '6/2/43': '12a72531 | b8570c9d | c3c42246 | a97656f8 | 3ec4be8d | 16ea3a24 | draw stock | draw stock | take discard 3♦ | take discard 3♦',
  '6/2/64': '2becc3f2 | a15eb851 | b5bba26f | 5cab76f5 | cf73da8a | ef83b168 | discard Q♥ | discard K♠ | discard 8♠ | discard 10♦',
  '6/2/85': '21bf869b | 133c1146 | 04bae1d3 | 4c76936a | 3f4d759b | 3e0e9648 | draw stock | draw stock | draw stock | take discard J♠',
  '6/2/106': '25a2c527 | 78cdec6f | 2e2d601a | b96b8d56 | 242d0de4 | acdbdba3 | discard J♣ | discard K♦ | discard K♦ | discard J♠',
  '6/2/127': '9df24138 | e7ec4ad6 | 0f19099a | e9798884 | 709ae3f9 | 23b0d802 | draw stock | draw stock | draw stock | take discard 5♠',
};

void main() {
  final positions = _positions();

  test('the positions are of every kind', () {
    final kinds = <String>{};
    for (final (name: _, state: s, legal: _) in positions) {
      final view = viewFor(s, s.turn);
      final h = [for (final m in s.history) m.action];
      if (h.isEmpty) kinds.add('upcard not yet decided');
      if (h.length == 1 && h.single is PassUpcard) kinds.add('one pass');
      if (h.length == 2 && h.every((a) => a is PassUpcard)) {
        kinds.add('both passes');
      }
      if (view.takenThisTurn != null) kinds.add('a card taken this turn');
      if (view.discardPile.isEmpty) kinds.add('an empty pile after a take');
      if (knownOpponentCards(view).isNotEmpty) kinds.add('known cards');
      for (var i = 1; i < h.length; i++) {
        if (h[i] is DrawStock &&
            h[i - 1] is Discard &&
            s.history[i].seat != s.turn) {
          kinds.add('a refused discard');
        }
      }
    }
    expect(kinds, {
      'upcard not yet decided',
      'one pass',
      'both passes',
      'a card taken this turn',
      'an empty pile after a take',
      'known cards',
      'a refused discard',
    });
  });

  test('every input, deal, guess and move is the pinned one', () async {
    expect({for (final p in positions) p.name: await _numbersOf(p)}, _pinned);
  });
}
