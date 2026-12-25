import 'package:test/test.dart';

import '../bin/src/opponent_memory.dart';

void main() {
  test('HoldsBack starts at 0 and follows what the opponent shows, both ways', () {
    expect(HoldsBack().number, closeTo(0, 1e-9));
    final back = HoldsBack(), quick = HoldsBack(), asGuessed = HoldsBack();
    for (var i = 0; i < 40; i++) {
      back.learn(share: .2, could: i.isEven); // 50% where 20% were guessed: log odds +1.4
      quick.learn(share: .4, could: i % 10 == 0); // 10% for 40%: -1.8
      asGuessed.learn(share: .25, could: i % 4 == 0);
    }
    expect(back.number, closeTo(1.4, .3));
    expect(quick.number, closeTo(-1.8, .5));
    expect(asGuessed.number, closeTo(0, .2));
    expect(HoldsBack(back.curve).number, back.number);
  });
}
