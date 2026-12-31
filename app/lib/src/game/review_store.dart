import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

/// The review of hand [handNo] of the game with [seed]; [tips] when a bot's
/// moves were shown while it was played.
typedef StoredReview = ({int seed, int handNo, bool tips, HandReview review});

/// Where the reviews of hands are kept.
abstract interface class ReviewStore {
  /// One review a hand, the last that was added. Skips damaged ones and those
  /// of another version.
  Future<List<StoredReview>> load();
  Future<void> add(StoredReview r);
}

/// The last review of each hand in [all].
List<StoredReview> _lastOfEach(Iterable<StoredReview> all) => [
  ...{for (final r in all) (r.seed, r.handNo): r}.values,
];

/// Keeps the reviews in memory (tests).
class MemoryReviewStore implements ReviewStore {
  final _all = <StoredReview>[];

  @override
  Future<List<StoredReview>> load() async => _lastOfEach(_all);

  @override
  Future<void> add(StoredReview r) async => _all.add(r);
}

/// `reviews.jsonl` in [dir], a line per review.
class FileReviewStore implements ReviewStore {
  FileReviewStore(this.dir);

  final Directory dir;

  File get _file => File('${dir.path}/reviews.jsonl');

  @override
  Future<List<StoredReview>> load() async {
    if (!await _file.exists()) return [];
    // Bytes that are no text damage only their own line.
    final text = utf8.decode(await _file.readAsBytes(), allowMalformed: true);
    return _lastOfEach([
      for (final line in const LineSplitter().convert(text)) ?_parse(line),
    ]);
  }

  static StoredReview? _parse(String line) {
    try {
      final json = jsonDecode(line) as Map<String, Object?>;
      return (
        seed: json['seed'] as int,
        handNo: json['hand'] as int,
        tips: json['tips'] as bool,
        review: HandReview.fromJson(json['review'] as Map<String, Object?>),
      );
    } on Object {
      return null;
    }
  }

  @override
  Future<void> add(StoredReview r) async {
    await dir.create(recursive: true);
    final line = jsonEncode({
      'seed': r.seed,
      'hand': r.handNo,
      'tips': r.tips,
      'review': r.review.toJson(),
    });
    final file = await _file.open(mode: FileMode.append);
    try {
      // The last line has no end if the app was closed while it was written.
      final length = await file.length();
      var cut = false;
      if (length > 0) {
        await file.setPosition(length - 1);
        cut = await file.readByte() != 10;
      }
      await file.setPosition(length);
      await file.writeString('${cut ? '\n' : ''}$line\n');
      await file.flush();
    } finally {
      await file.close();
    }
  }
}
