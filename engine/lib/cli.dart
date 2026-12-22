/// What the command-line tools share. Not part of `gin_engine.dart`, so the
/// app does not see it.
library;

import 'dart:io';

export 'src/options.dart';

/// Writes [lines] to the file at [path], overwritten, as they come. After an
/// error, which it passes on, it leaves no file.
Future<void> writeLines(String path, Stream<String> lines) async {
  final file = File(path);
  final sink = file.openWrite();
  var done = false;
  try {
    try {
      await lines.forEach(sink.writeln);
    } finally {
      await sink.close();
    }
    done = true;
  } finally {
    // Only a file: the path may be a pipe or /dev/stdout.
    if (!done &&
        FileSystemEntity.typeSync(path, followLinks: false) ==
            FileSystemEntityType.file) {
      file.deleteSync();
    }
  }
}
