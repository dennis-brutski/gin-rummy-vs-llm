// app/LICENSE: the licence texts Flutter collects into the app, read as text.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The names and texts of the sections, split the way Flutter does it.
List<(String, String)> _sections() => [
  for (final section
      in File('LICENSE').readAsStringSync().split('\n${'-' * 80}\n'))
    (
      section.substring(0, section.indexOf('\n\n')),
      section.substring(section.indexOf('\n\n') + 2),
    ),
];

void main() {
  test('names everything the app brings along, in order', () {
    expect(
      [for (final (name, _) in _sections()) name],
      [
        'Gin Rummy vs Local AI',
        'Inter',
        'Space Grotesk',
        'llama.cpp',
        'JSON for Modern C++',
        'cpp-httplib',
      ],
    );
  });

  for (final (name, source) in const [
    ('Gin Rummy vs Local AI', '../LICENSE'),
    ('Inter', 'assets/fonts/Inter-OFL.txt'),
    ('Space Grotesk', 'assets/fonts/SpaceGrotesk-OFL.txt'),
  ]) {
    test('$name has the text of $source', () {
      final text = _sections().singleWhere((s) => s.$1 == name).$2;
      expect(text.trim(), File(source).readAsStringSync().trim());
    });
  }

  for (final (name, copyright) in const [
    ('llama.cpp', 'Copyright (c) 2023-2026 The ggml authors'),
    ('JSON for Modern C++', 'Copyright (c) 2013-2025 Niels Lohmann'),
    ('cpp-httplib', 'Copyright (c) 2017 yhirose'),
  ]) {
    test('$name has the MIT text with its own copyright line', () {
      final text = _sections().singleWhere((s) => s.$1 == name).$2;
      expect(
        text,
        contains(
          'The above copyright notice and this permission notice shall be '
          'included',
        ),
      );
      final mit = File('../LICENSE').readAsStringSync().trim();
      expect(
        text.trim(),
        mit.replaceFirst(RegExp(r'^Copyright .*$', multiLine: true), copyright),
      );
    });
  }
}
