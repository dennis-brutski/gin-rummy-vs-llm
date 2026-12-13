/// The `--name value` pairs of [args].
///
/// Throws a [FormatException] for a name not in [known] or a missing value.
Map<String, String> parseOptions(List<String> args, Set<String> known) {
  final opts = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (!a.startsWith('--') || !known.contains(a.substring(2))) {
      throw FormatException('unknown argument "$a"');
    }
    if (i + 1 >= args.length) throw FormatException('missing value for $a');
    opts[a.substring(2)] = args[++i];
  }
  return opts;
}
