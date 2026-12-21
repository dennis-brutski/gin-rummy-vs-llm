// SPIKE: today's Teacher and teacher-win at set scores. Reads position lines,
// takes [perKind] that offer a knock or gin and [perKind] that don't, and
// replays each at every score of [_scores] (the player to move's first). For
// every [step]th case from [offset] prints a JSON line: both picks, and both
// Teachers' values (points; win chance in percent) for every legal move.
//
//   dart run bin/score_cases.dart positions.jsonl <perKind> <step> <offset>
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

const _scores = [
  (95, 50), (90, 60), (98, 80), (85, 20), (75, 40), (95, 0), //
  (50, 95), (60, 90), (80, 98), (20, 85), (40, 75), (0, 95), //
  (90, 90), (95, 95), (80, 85), (85, 80), (70, 70), //
  (50, 50), (30, 60), (60, 30),
];

Future<void> main(List<String> args) async {
  // With a fifth argument, a score_cases output: only its cases where the
  // two Teachers differ, valued again by teacher-win on 640 fresh deals.
  final recheck = args.length > 4
      ? {
          for (final l in File(args[4]).readAsLinesSync())
            if (jsonDecode(l)
                case {'teacher': final String t, 'win': final String w}
                when t != w)
              _key(jsonDecode(l) as Map),
        }
      : null;
  final perKind = int.parse(args[1]);
  final step = int.parse(args[2]);
  final offset = int.parse(args[3]);
  final knocks = <Map<String, Object?>>[];
  final others = <Map<String, Object?>>[];
  for (final text in await File(args[0]).readAsLines()) {
    if (knocks.length >= perKind && others.length >= perKind) break;
    final line = jsonDecode(text) as Map<String, Object?>;
    final legal = (line['legal']! as List).cast<String>();
    final knock = legal.any((a) => a.startsWith('knock') || a.contains('gin'));
    final list = knock ? knocks : others;
    if (list.length < perKind) list.add(line);
  }
  var n = 0;
  for (final (mine, theirs) in _scores) {
    for (final (kind, list) in [('knock', knocks), ('other', others)]) {
      for (final line in list) {
        if (n++ % step != offset) continue;
        final turn = line['turn']! as int;
        final s = stateFromPositionLine({
          ...line,
          'scores': turn == 0 ? [mine, theirs] : [theirs, mine],
        });
        final view = viewFor(s, s.turn);
        final key = _key({
          'score': '$mine-$theirs',
          'kind': kind,
          'seed': s.seed,
          'hand': [for (final c in view.hand) '$c'],
        });
        if (recheck != null && !recheck.contains(key)) continue;
        final legal = [
          for (final id in line['legal']! as List) actionFromId(id as String),
        ];
        if (recheck != null) {
          final fresh = TeacherPlayer(
            seed: s.seed + 7919,
            deals: 640,
            goal: TeacherGoal.winChance,
          ).decideNow(view, legal);
          stdout.writeln(
            jsonEncode({'key': key, 'fresh': fresh.meta['values']}),
          );
          continue;
        }
        final points = TeacherPlayer(seed: s.seed).decideNow(view, legal);
        final win = TeacherPlayer(
          seed: s.seed,
          goal: TeacherGoal.winChance,
        ).decideNow(view, legal);
        stdout.writeln(
          jsonEncode({
            'score': '$mine-$theirs',
            'kind': kind,
            'seed': s.seed,
            'hand': [for (final c in view.hand) '$c'],
            'teacher': points.action.id,
            'win': win.action.id,
            'points_values': points.meta['values'],
            'win_values': win.meta['values'],
          }),
        );
      }
    }
  }
}

String _key(Map<Object?, Object?> r) =>
    '${r['score']}|${r['kind']}|${r['seed']}|${(r['hand']! as List).join(' ')}';
