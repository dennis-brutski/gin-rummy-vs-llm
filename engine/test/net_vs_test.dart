import 'package:test/test.dart';

import '../bin/src/net_vs_command.dart';

/// 640 → 16 → 16 → 160, small enough to load fast.
const weights = 'test/net/tiny.json';

void main() {
  test('prints a line per game and the summary', () async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await netVsCommand([weights, 'greedy', '2', '5'], out, err);
    expect(code, 0, reason: '$err');
    final lines = '$out'.trim().split('\n');
    expect(lines, hasLength(3));
    expect(
      lines.take(2).map((l) => RegExp(r'^game (\d) seed (\d)').firstMatch(l)),
      everyElement(isNotNull),
    );
    expect(
      lines.take(2).map((l) => l.substring(0, 'game 1 seed 5'.length)),
      unorderedEquals(['game 1 seed 5', 'game 2 seed 6']),
    );
    expect(
      lines.first,
      matches(RegExp(r'\(net in seat [01]\): (net|greedy) won')),
    );
    expect(
      lines.last,
      matches(
        RegExp(r'^net won [0-2] of 2; points per game net \d+, greedy \d+$'),
      ),
    );
  });

  test('wrong arguments print the usage and exit with 64', () async {
    for (final args in [
      <String>[],
      [weights, 'greedy', '2'],
      [weights, 'greedy', '2', '5', '6'],
      [weights, 'greedy', 'x', '5'],
      [weights, 'greedy', '0', '5'],
      [weights, 'greedy', '2', 'x'],
      [weights, 'gredy', '2', '5'],
      ['test/net/missing.json', 'greedy', '2', '5'],
    ]) {
      final err = StringBuffer();
      expect(
        await netVsCommand(args, StringBuffer(), err),
        64,
        reason: '$args',
      );
      expect(
        '$err',
        contains('usage: dart run bin/net_vs.dart'),
        reason: '$args',
      );
    }
  });

  test('says why the weights or the opponent are wrong', () async {
    final err = StringBuffer();
    await netVsCommand(
      ['test/net/missing.json', 'greedy', '2', '5'],
      StringBuffer(),
      err,
    );
    expect('$err', contains('test/net/missing.json'));
  });
}
