import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/hugging_face.dart';
import 'package:gin_llm/gin_llm.dart';

void main() {
  group('parseModelLink', () {
    const repo = (owner: 'someone', repo: 'gin-0.8b', file: null);
    const withFile = (owner: 'someone', repo: 'gin-0.8b', file: 'gin.gguf');

    for (final text in [
      'https://huggingface.co/someone/gin-0.8b',
      'https://huggingface.co/someone/gin-0.8b/',
      'https://huggingface.co/someone/gin-0.8b/tree/main',
      'huggingface.co/someone/gin-0.8b',
      '  https://huggingface.co/someone/gin-0.8b  ',
      'https://huggingface.co/someone/gin-0.8b#readme',
    ]) {
      test('reads the repo from "$text"', () {
        expect(parseModelLink(text), repo);
      });
    }

    for (final text in [
      'https://huggingface.co/someone/gin-0.8b/blob/main/gin.gguf',
      'https://huggingface.co/someone/gin-0.8b/resolve/main/gin.gguf?download=true',
      'hf://someone/gin-0.8b/gin.gguf',
    ]) {
      test('reads the file from "$text"', () {
        expect(parseModelLink(text), withFile);
      });
    }

    for (final text in [
      'https://example.com/a/b',
      'huggingface.co/someone',
      '',
      'https://huggingface.co/datasets/someone/data',
      'huggingface.co/spaces/x/y',
      'huggingface.co/docs/hub',
      'https://huggingface.co/models/someone/gin',
      'https://huggingface.co/api/models/someone',
    ]) {
      test('gives null for "$text"', () {
        expect(parseModelLink(text), isNull);
      });
    }
  });

  group('parseGinRummyJson', () {
    test('reads every field', () {
      final j = parseGinRummyJson(
        '{"name":"Gin 0.8B","file":"gin-0.8b-Q4_K_M.gguf","answer":"score",'
        '"rules":false,"prompt":"v2"}',
      );
      expect(j.name, 'Gin 0.8B');
      expect(j.file, 'gin-0.8b-Q4_K_M.gguf');
      expect(j.answer, AnswerMode.score);
      expect(j.rules, isFalse);
      expect(j.prompt, 'v2');
    });

    test('with only file: no name, no answer, rules on', () {
      final j = parseGinRummyJson('{"file":"a.gguf"}');
      expect(j.file, 'a.gguf');
      expect(j.name, isNull);
      expect(j.answer, isNull);
      expect(j.rules, isTrue);
      expect(j.prompt, isNull);
    });

    test('reads the other answer wire names', () {
      expect(
        parseGinRummyJson('{"file":"a.gguf","answer":"json_action"}').answer,
        AnswerMode.jsonAction,
      );
      expect(
        parseGinRummyJson('{"file":"a.gguf","answer":"json_reason"}').answer,
        AnswerMode.jsonReason,
      );
    });

    for (final text in ['{', '{}', '{"file":"a.gguf","answer":"letter"}', '[]']) {
      test('throws FormatException for $text', () {
        expect(() => parseGinRummyJson(text), throwsFormatException);
      });
    }
  });

  group('HttpHuggingFace', () {
    late HttpServer server;
    late void Function(HttpRequest) handle;
    late HttpHuggingFace hf;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) => handle(r));
      hf = HttpHuggingFace(baseUrl: 'http://127.0.0.1:${server.port}');
    });

    tearDown(() => server.close(force: true));

    void reply(HttpRequest r, int status, [String body = '']) {
      r.response.statusCode = status;
      r.response.write(body);
      r.response.close();
    }

    test('lists the .gguf files of the tree with their sizes', () async {
      String? path;
      handle = (r) {
        path = r.uri.path;
        reply(
          r,
          200,
          '[{"type":"file","path":"a.gguf","size":5},'
          '{"type":"file","path":"README.md","size":1},'
          '{"type":"directory","path":"sub"}]',
        );
      };
      expect(await hf.ggufFiles('someone', 'gin'), [(path: 'a.gguf', bytes: 5)]);
      expect(path, '/api/models/someone/gin/tree/main');
    });

    test('takes the LFS size when present', () async {
      handle = (r) => reply(
        r,
        200,
        '[{"type":"file","path":"b.gguf","size":134,"lfs":{"size":530000000}}]',
      );
      expect(await hf.ggufFiles('someone', 'gin'), [(path: 'b.gguf', bytes: 530000000)]);
    });

    test('401 on the tree: Repo not found or private', () async {
      handle = (r) => reply(r, 401);
      await expectLater(
        hf.ggufFiles('someone', 'gin'),
        throwsA(isA<HuggingFaceException>().having((e) => e.message, 'message', 'Repo not found or private')),
      );
    });

    test('404 on the tree: Repo not found or private', () async {
      handle = (r) => reply(r, 404);
      await expectLater(
        hf.ggufFiles('someone', 'gin'),
        throwsA(isA<HuggingFaceException>().having((e) => e.message, 'message', 'Repo not found or private')),
      );
    });

    test('no .gguf in the tree: No .gguf file in this repo', () async {
      handle = (r) => reply(r, 200, '[{"type":"file","path":"README.md","size":1}]');
      await expectLater(
        hf.ggufFiles('someone', 'gin'),
        throwsA(isA<HuggingFaceException>().having((e) => e.message, 'message', 'No .gguf file in this repo')),
      );
    });

    test('escapes owner and repo in the address', () async {
      String? tree;
      String? json;
      handle = (r) {
        if (r.uri.path.endsWith('gin-rummy.json')) {
          json = r.requestedUri.toString();
          reply(r, 404);
        } else {
          tree = r.requestedUri.toString();
          reply(r, 200, '[{"type":"file","path":"a.gguf","size":5}]');
        }
      };
      expect(await hf.ggufFiles('a%2Fzz', 'b c'), [(path: 'a.gguf', bytes: 5)]);
      expect(await hf.ginRummyJson('a%2Fzz', 'b c'), isNull);
      expect(tree, endsWith('/api/models/a%252Fzz/b%20c/tree/main'));
      expect(json, endsWith('/a%252Fzz/b%20c/resolve/main/gin-rummy.json'));
    });

    test('reads gin-rummy.json', () async {
      String? path;
      handle = (r) {
        path = r.uri.path;
        reply(r, 200, '{"file":"a.gguf"}');
      };
      expect(await hf.ginRummyJson('someone', 'gin'), '{"file":"a.gguf"}');
      expect(path, '/someone/gin/resolve/main/gin-rummy.json');
    });

    test('404 on gin-rummy.json gives null', () async {
      handle = (r) => reply(r, 404);
      expect(await hf.ginRummyJson('someone', 'gin'), isNull);
    });

    test('no server: No connection to Hugging Face', () async {
      final port = server.port;
      await server.close(force: true);
      final offline = HttpHuggingFace(baseUrl: 'http://127.0.0.1:$port');
      await expectLater(
        offline.ggufFiles('someone', 'gin'),
        throwsA(isA<HuggingFaceException>().having((e) => e.message, 'message', 'No connection to Hugging Face')),
      );
    });
  });
}
