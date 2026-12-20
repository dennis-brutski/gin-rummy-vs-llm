// The --teacher option of bin/positions.dart and bin/label.dart.
import 'package:gin_engine/gin_engine.dart';

/// How --teacher reads in a usage text.
const teacherOptionHelp =
    '<deals, at least 2, or a Teacher by name, '
    'such as teacher:640:2+end80+saved8>';

/// The Teacher that --teacher [value] names, made from a game seed: a number N
/// is `teacher:N`; otherwise a name that [botByName] turns into a
/// [TeacherPlayer]. Null for anything else.
TeacherPlayer Function(int seed)? teacherOption(String value) {
  final name = int.tryParse(value) == null ? value : 'teacher:$value';
  if (!isBotName(name) || botByName(name, 0) is! TeacherPlayer) return null;
  return (seed) => botByName(name, seed) as TeacherPlayer;
}
