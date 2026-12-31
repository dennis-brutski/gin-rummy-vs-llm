import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/review_store.dart';

import 'support/fake_review_run.dart';

void main() {
  late Directory dir;
  late File file;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('reviews');
    file = File('${dir.path}/reviews.jsonl');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  StoredReview stored(int handNo, {double after = 0.5, bool tips = false}) => (
    seed: 7,
    handNo: handNo,
    tips: tips,
    review: reviewWith(
      after: after,
      cards: -0.1,
      costly: [(4, 'discard K♦', 'knock, discarding K♦', 0.4, 0.5)],
    ),
  );

  test('a review comes back after a restart', () async {
    expect(await FileReviewStore(dir).load(), isEmpty);
    await FileReviewStore(dir).add(stored(1, tips: true));
    await FileReviewStore(dir).add(stored(2));
    final [first, second] = await FileReviewStore(dir).load();
    expect((first.seed, first.handNo, first.tips), (7, 1, true));
    expect(first.review.toJson(), stored(1).review.toJson());
    expect((second.seed, second.handNo, second.tips), (7, 2, false));
  });

  test('a damaged line and another version are skipped', () async {
    final store = FileReviewStore(dir);
    await store.add(stored(1));
    final other = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    (other['review']! as Map)['version'] = 0;
    file.writeAsStringSync(
      '${jsonEncode(other..['hand'] = 9)}\n{}\n[1]\n\n',
      mode: FileMode.append,
    );
    file.writeAsBytesSync([0xff, 0xfe, 10], mode: FileMode.append);
    await store.add(stored(2));
    expect([for (final r in await store.load()) r.handNo], [1, 2]);
  });

  test('a review after a line cut short is kept', () async {
    file.writeAsStringSync('{"seed":7,"ha');
    await FileReviewStore(dir).add(stored(2));
    expect([for (final r in await FileReviewStore(dir).load()) r.handNo], [2]);
  });

  test('the last line of a hand counts', () async {
    for (final store in [FileReviewStore(dir), MemoryReviewStore()]) {
      await store.add(stored(1, after: 0.2));
      await store.add(stored(1, after: 0.8));
      expect((await store.load()).single.review.after, 0.8);
    }
  });
}
