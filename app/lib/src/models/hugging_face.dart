import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:gin_llm/gin_llm.dart';

/// A Hugging Face model repo and, for a file link, the file in it.
typedef ModelLink = ({String owner, String repo, String? file});

/// Reads a Hugging Face model link: `https://huggingface.co/<owner>/<repo>`
/// (with or without `https://`, with a trailing part such as `/tree/main`),
/// a file link `…/blob/main/<file>` or `…/resolve/main/<file>`, or
/// `hf://<owner>/<repo>/<file>`. Null for anything else.
ModelLink? parseModelLink(String text) {
  var t = text.trim();
  final query = t.indexOf(RegExp('[?#]'));
  if (query >= 0) t = t.substring(0, query);

  if (t.startsWith('hf://')) {
    final parts = _parts(t.substring('hf://'.length));
    if (parts.length < 2) return null;
    final file = parts.length > 2 ? parts.sublist(2).join('/') : null;
    return (owner: parts[0], repo: parts[1], file: file);
  }

  t = t.replaceFirst(RegExp('^https?://', caseSensitive: false), '');
  t = t.replaceFirst(RegExp('^www\\.', caseSensitive: false), '');
  const host = 'huggingface.co/';
  if (!t.toLowerCase().startsWith(host)) return null;
  final parts = _parts(t.substring(host.length));
  if (parts.length < 2) return null;
  if (_reservedPaths.contains(parts[0].toLowerCase())) return null;

  String? file;
  if (parts.length >= 5 && (parts[2] == 'blob' || parts[2] == 'resolve')) {
    file = parts.sublist(4).join('/');
  }
  return (owner: parts[0], repo: parts[1], file: file);
}

/// First path segments on huggingface.co that are not a model owner.
const _reservedPaths = {
  'api',
  'blog',
  'chat',
  'collections',
  'datasets',
  'docs',
  'enterprise',
  'join',
  'learn',
  'login',
  'logout',
  'models',
  'new',
  'notifications',
  'organizations',
  'papers',
  'posts',
  'pricing',
  'search',
  'settings',
  'spaces',
  'tasks',
};

List<String> _parts(String path) =>
    path.split('/').where((p) => p.isNotEmpty).toList();

/// The settings a model's repo gives in its `gin-rummy.json`.
class GinRummyJson {
  const GinRummyJson({
    required this.file,
    this.name,
    this.answer,
    this.rules = true,
    this.prompt,
  });

  /// The label in the app; null: the file name without `.gguf`.
  final String? name;

  /// The `.gguf` file in the same repo.
  final String file;

  /// The answer mode; null: the app's setting decides.
  final AnswerMode? answer;

  /// Whether the prompt carries the rules.
  final bool rules;

  /// The prompt version the model was trained on.
  final String? prompt;
}

/// Reads a `gin-rummy.json`. Throws [FormatException] with a plain-words
/// message when it is not JSON, names no `file` or has an unknown `answer`.
GinRummyJson parseGinRummyJson(String text) {
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    throw const FormatException('gin-rummy.json is not valid JSON');
  }
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('gin-rummy.json is not a JSON object');
  }
  final file = decoded['file'];
  if (file is! String || file.isEmpty) {
    throw const FormatException('gin-rummy.json names no file');
  }
  final answerWire = decoded['answer'];
  AnswerMode? answer;
  if (answerWire != null) {
    answer = AnswerMode.values.where((m) => m.wire == answerWire).firstOrNull;
    if (answer == null) {
      throw FormatException(
        'gin-rummy.json has an unknown answer: $answerWire',
      );
    }
  }
  final name = decoded['name'];
  final rules = decoded['rules'];
  final prompt = decoded['prompt'];
  return GinRummyJson(
    file: file,
    name: name is String ? name : null,
    answer: answer,
    rules: rules is bool ? rules : true,
    prompt: prompt is String ? prompt : null,
  );
}

/// A file in a repo and its size in bytes.
typedef RepoFile = ({String path, int bytes});

/// What the app reads from Hugging Face.
abstract interface class HuggingFace {
  /// The `.gguf` files at the top of the repo, with their sizes.
  Future<List<RepoFile>> ggufFiles(String owner, String repo);

  /// The repo's `gin-rummy.json`, or null when it has none.
  Future<String?> ginRummyJson(String owner, String repo);
}

/// An error from Hugging Face, in plain words.
class HuggingFaceException implements Exception {
  const HuggingFaceException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// [HuggingFace] over `dart:io`'s [HttpClient].
class HttpHuggingFace implements HuggingFace {
  HttpHuggingFace({
    this.baseUrl = 'https://huggingface.co',
    this.timeout = const Duration(seconds: 10),
  });

  final String baseUrl;

  /// Per call.
  final Duration timeout;

  @override
  Future<List<RepoFile>> ggufFiles(String owner, String repo) async {
    final (status, body) = await _get([
      'api',
      'models',
      owner,
      repo,
      'tree',
      'main',
    ]);
    if (status == 401 || status == 404) {
      throw const HuggingFaceException('Repo not found or private');
    }
    if (status != 200) {
      throw const HuggingFaceException('No connection to Hugging Face');
    }
    final files = <RepoFile>[];
    final Object? entries;
    try {
      entries = jsonDecode(body);
    } on FormatException {
      throw const HuggingFaceException('No connection to Hugging Face');
    }
    if (entries is List) {
      for (final e in entries.whereType<Map<String, Object?>>()) {
        final path = e['path'];
        if (e['type'] != 'file' || path is! String) continue;
        if (!path.toLowerCase().endsWith('.gguf')) continue;
        final lfs = e['lfs'];
        final lfsSize = lfs is Map ? lfs['size'] : null;
        final size = lfsSize is int ? lfsSize : e['size'];
        files.add((path: path, bytes: size is int ? size : 0));
      }
    }
    if (files.isEmpty) {
      throw const HuggingFaceException('No .gguf file in this repo');
    }
    return files;
  }

  @override
  Future<String?> ginRummyJson(String owner, String repo) async {
    final (status, body) = await _get([
      owner,
      repo,
      'resolve',
      'main',
      'gin-rummy.json',
    ]);
    if (status == 404) return null;
    if (status == 401) {
      throw const HuggingFaceException('Repo not found or private');
    }
    if (status != 200) {
      throw const HuggingFaceException('No connection to Hugging Face');
    }
    return body;
  }

  /// GETs [segments] under [baseUrl], each segment escaped.
  Future<(int, String)> _get(List<String> segments) async {
    final base = Uri.parse(baseUrl);
    final url = base.replace(
      pathSegments: [
        ...base.pathSegments.where((s) => s.isNotEmpty),
        ...segments,
      ],
    );
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      return await () async {
        final request = await client.getUrl(url);
        final response = await request.close();
        final body = await response.transform(utf8.decoder).join();
        return (response.statusCode, body);
      }().timeout(timeout);
    } on SocketException {
      throw const HuggingFaceException('No connection to Hugging Face');
    } on HttpException {
      throw const HuggingFaceException('No connection to Hugging Face');
    } on HandshakeException {
      throw const HuggingFaceException('No connection to Hugging Face');
    } finally {
      client.close(force: true);
    }
  }
}
