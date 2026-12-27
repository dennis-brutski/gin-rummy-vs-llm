import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

/// A finished game of a match: its number, who won (null: nobody), and per
/// side the decisions with a choice and the time they took.
final class PlayedGame {
  const PlayedGame(
    this.number, {
    required this.winner,
    required this.moves,
    required this.micros,
  });

  /// Throws a [FormatException] or a [TypeError] if [json] is no game.
  factory PlayedGame.fromJson(Map<String, Object?> json) => PlayedGame(
    json['game']! as int,
    winner: switch (json['winner']) {
      null => null,
      final name => _names.entries.firstWhere((e) => e.value == name).key,
    },
    moves: _bySide(json['moves']),
    micros: _bySide(json['micros']),
  );

  final int number;
  final Side? winner;

  /// Both by side, side A first.
  final List<int> moves;
  final List<int> micros;

  Map<String, Object?> toJson() => {
    'game': number,
    'winner': _names[winner],
    'moves': moves,
    'micros': micros,
  };

  static const _names = {Side.a: 'level', Side.b: 'opponent'};

  static List<int> _bySide(Object? json) => switch (json) {
    [final int a, final int b] => [a, b],
    _ => throw const FormatException('not a number per side'),
  };
}

/// The file with the finished games of a match, one per line after a first
/// line that says which match it is. A stopped match goes on from it.
final class MatchRecord {
  MatchRecord._(this._file, this.games);

  /// Opens the file at [path] for the match that [match] describes, or makes
  /// it. A last line that was cut off is dropped.
  ///
  /// Throws a [FormatException], and leaves the file as it is, if it is the
  /// record of another match or none at all.
  factory MatchRecord.open(String path, Map<String, Object?> match) {
    final header = utf8.encode('${jsonEncode(match)}\n');
    final file = File(path);
    final bytes = file.existsSync() ? file.readAsBytesSync() : const <int>[];
    // Only whole lines count.
    var end = bytes.lastIndexOf(0x0a) + 1;
    final games = <int, PlayedGame>{};
    if (end == 0) {
      if (!_startsWith(header, bytes)) throw _another(path);
    } else {
      if (!_startsWith(bytes, header)) throw _another(path);
      final lines = const LineSplitter().convert(
        utf8.decode(bytes.sublist(header.length, end), allowMalformed: true),
      );
      for (final (i, line) in lines.indexed) {
        final game = _game(line);
        if (game == null) {
          throw FormatException('$path line ${i + 2} is not a game');
        }
        games[game.number] = game;
      }
    }
    final open = file.openSync(mode: FileMode.append);
    open.truncateSync(end);
    open.setPositionSync(end);
    if (end == 0) open.writeFromSync(header);
    return MatchRecord._(open, games);
  }

  final RandomAccessFile _file;

  /// The games that were in the file, by number.
  final Map<int, PlayedGame> games;

  void add(PlayedGame game) =>
      _file.writeStringSync('${jsonEncode(game.toJson())}\n');

  void close() => _file.closeSync();

  static FormatException _another(String path) => FormatException(
    '$path is not the record of this match (level, opponent, networks and '
    'seed must be the same)',
  );

  static bool _startsWith(List<int> all, List<int> start) =>
      all.length >= start.length &&
      start.indexed.every((byte) => all[byte.$1] == byte.$2);

  static PlayedGame? _game(String line) {
    try {
      return PlayedGame.fromJson(jsonDecode(line) as Map<String, Object?>);
      // Whatever else it is, it is not a game.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      return null;
    }
  }
}
