import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

import 'look_ahead/net_files.dart';
import 'look_ahead/nets.dart';

void main() {
  test('makes each bot from its name', () {
    expect(botByName('greedy', 1), isA<GreedyPlayer>());
    expect(botByName('random', 1), isA<RandomPlayer>());
    expect(botByName('careful', 1), isA<CarefulPlayer>());
    expect(botByName('patient', 1), isA<PatientPlayer>());
  });

  test('every listed name makes a bot of that name', () {
    expect(botNames, hasLength(4));
    for (final name in botNames) {
      expect(botByName(name, 1).name, name);
    }
  });

  test('gives the seed to the random bot', () async {
    final view = viewFor(newGame(1), 0);
    final legal = [for (final c in fullDeck()) Discard(c)];
    Future<Action> first(int seed) async =>
        (await botByName('random', seed).decide(view, legal)).action;
    for (final seed in [1, 2, 3]) {
      expect(
        await first(seed),
        (await RandomPlayer(seed).decide(view, legal)).action,
      );
    }
  });

  test('an unknown name throws an error that lists the valid ones', () {
    expect(
      () => botByName('gredy', 1),
      throwsA(
        isA<ArgumentError>().having(
          (e) => '$e',
          'text',
          allOf(
            contains('gredy'),
            contains('greedy'),
            contains('random'),
            contains('careful'),
            contains('patient'),
          ),
        ),
      ),
    );
  });

  group('teacher', () {
    test('with its defaults, or given deals and margin', () {
      for (final (name, deals, margin) in [
        ('teacher', 160, 2.0),
        ('teacher:40', 40, 2.0),
        ('teacher:40:1.5', 40, 1.5),
      ]) {
        expect(isBotName(name), isTrue, reason: name);
        expect(
          botByName(name, 7),
          isA<TeacherPlayer>()
              .having((t) => t.seed, 'seed', 7)
              .having((t) => t.deals, 'deals', deals)
              .having((t) => t.margin, 'margin', margin),
        );
      }
    });

    test('with bad settings is no bot', () {
      for (final name in [
        'teacher:', 'teacher:x', 'teacher:1', 'teacher:-5', 'teacher:40:', //
        'teacher:40:x', 'teacher:40:-1', 'teacher:40:NaN', 'teacher:40:2:1',
        'teachers', 'greedy:40',
      ]) {
        expect(isBotName(name), isFalse, reason: name);
        expect(() => botByName(name, 1), throwsArgumentError, reason: name);
      }
    });

    test('that values the chance to win, with the same settings', () {
      for (final (name, deals, margin) in [
        ('teacher-win', 160, 2.0),
        ('teacher-win:40', 40, 2.0),
        ('teacher-win:40:1.5', 40, 1.5),
      ]) {
        expect(isBotName(name), isTrue, reason: name);
        expect(
          botByName(name, 7),
          isA<TeacherPlayer>()
              .having((t) => t.name, 'name', 'teacher-win')
              .having((t) => t.seed, 'seed', 7)
              .having((t) => t.deals, 'deals', deals)
              .having((t) => t.margin, 'margin', margin),
        );
      }
      expect(botByName('teacher:40', 7).name, 'teacher');
      expect(botNamesHelp, contains('teacher-win[:deals[:margin]]'));
    });

    test('that values the chance to win, with bad settings is no bot', () {
      for (final name in [
        'teacher-win:', 'teacher-win:x', 'teacher-win:1', //
        'teacher-win:40:', 'teacher-win:40:-1', 'teacher-win:40:NaN',
        'teacher-win:40:2:1', 'teacher-wins', 'teacher-',
      ]) {
        expect(isBotName(name), isFalse, reason: name);
        expect(() => botByName(name, 1), throwsArgumentError, reason: name);
      }
    });
  });

  group('options', () {
    test('careful and the Teachers take them, in any order', () {
      for (final (name, end, saved) in [
        ('careful+end80', 80, 0),
        ('careful+saved8', null, 8),
        ('careful+end80+saved8', 80, 8),
        ('careful+saved8+end80', 80, 8),
        ('careful+end1', 1, 0),
        ('careful+end99', 99, 0),
      ]) {
        expect(isBotName(name), isTrue, reason: name);
        expect(
          botByName(name, 1),
          isA<CarefulPlayer>()
              .having((p) => p.options.endKnockAt, 'end', end)
              .having((p) => p.options.savedWeight, 'saved', saved),
          reason: name,
        );
      }
      expect(botByName('careful+saved8+end80', 1).name, 'careful+end80+saved8');
    });

    test('a Teacher keeps its settings', () {
      for (final (name, deals, margin, goal, options) in [
        ('teacher+end80', 160, 2.0, TeacherGoal.points, 'end80'),
        ('teacher:640:2+saved16', 640, 2.0, TeacherGoal.points, 'saved16'),
        ('teacher-win:160+end90', 160, 2.0, TeacherGoal.winChance, 'end90'),
      ]) {
        expect(isBotName(name), isTrue, reason: name);
        expect(
          botByName(name, 7),
          isA<TeacherPlayer>()
              .having((t) => t.seed, 'seed', 7)
              .having((t) => t.deals, 'deals', deals)
              .having((t) => t.margin, 'margin', margin)
              .having((t) => t.goal, 'goal', goal)
              .having((t) => t.options.label, 'options', options),
          reason: name,
        );
      }
    });

    test('a Teacher margin may still contain a +', () {
      for (final (name, margin, options) in [
        ('teacher:40:+2', 2.0, ''),
        ('teacher:40:1e+2', 100.0, ''),
        ('teacher:40:+2+end80', 2.0, 'end80'),
        ('teacher-win:40:1e+2+saved8+end80', 100.0, 'end80+saved8'),
      ]) {
        expect(isBotName(name), isTrue, reason: name);
        expect(
          botByName(name, 7),
          isA<TeacherPlayer>()
              .having((t) => t.deals, 'deals', 40)
              .having((t) => t.margin, 'margin', margin)
              .having((t) => t.options.label, 'options', options),
          reason: name,
        );
      }
      for (final name in [
        'teacher:40:+2+end80+end90',
        'teacher:40:+2+fast',
        'teacher:40:1e+2+',
      ]) {
        expect(isBotName(name), isFalse, reason: name);
      }
    });

    test('bad ones are no bot, and the error lists the valid names', () {
      for (final name in [
        'greedy+end80', 'random+saved8', 'patient+end80', 'careful+end0', //
        'careful+end100', 'careful+saved0', 'careful+end80+end90',
        'careful+saved8+saved9', 'careful+fast', 'careful+', 'careful+end',
        'careful+end-5', 'careful+endx', 'careful+saved', 'teacher:x+end80',
        'teacher+end80+', '+end80',
      ]) {
        expect(isBotName(name), isFalse, reason: name);
        expect(
          () => botByName(name, 1),
          throwsA(
            isA<ArgumentError>().having(
              (e) => '$e',
              'text',
              allOf(
                contains('careful'),
                contains('end<T>'),
                contains('saved<W>'),
              ),
            ),
          ),
          reason: name,
        );
      }
    });

    test('the help mentions them', () {
      expect(botNamesHelp, contains('careful[+end<T>][+saved<W>]'));
      expect(
        botNamesHelp,
        contains('teacher[:deals[:margin]][+end<T>][+saved<W>]'),
      );
    });
  });

  group('net-search', () {
    late Directory dir;
    late String net;
    late String dealing;
    setUpAll(() {
      dir = Directory.systemTemp.createTempSync('net_search_name');
      net = writeBinaryNet(
        '${dir.path}/net.bin',
        randomNet(netInputs, netOutputs, 1),
      );
      dealing = writeJsonNet(
        '${dir.path}/dealing.json',
        randomNet(dealInputs, dealOutputs, 2),
      );
    });
    tearDownAll(() => dir.deleteSync(recursive: true));

    test('with its defaults, or given numbers of deals, on one core', () {
      final defaults = NetSearchPlayer(
        net: neverEnds,
        dealing: neverEnds,
        seed: 1,
      );
      for (final (numbers, deals, mostDeals) in [
        ('', defaults.deals, defaults.mostDeals),
        (':40', 40, defaults.mostDeals),
        (':40:80', 40, 80),
        (':2:2', 2, 2),
      ]) {
        final name = 'net-search:$net:$dealing$numbers';
        expect(isBotName(name), isTrue, reason: name);
        expect(
          botByName(name, 7),
          isA<NetSearchPlayer>()
              .having((p) => p.seed, 'seed', 7)
              .having((p) => p.deals, 'deals', deals)
              .having((p) => p.mostDeals, 'mostDeals', mostDeals)
              .having((p) => p.margin, 'margin', defaults.margin)
              .having((p) => p.cores, 'cores', 1),
          reason: name,
        );
      }
    });

    test('loads the weights at a path once, for net: too', () {
      final a = botByName('net-search:$net:$dealing', 1) as NetSearchPlayer;
      final b = botByName('net-search:$net:$dealing:4', 2) as NetSearchPlayer;
      expect(b.net, same(a.net));
      expect(b.dealing, same(a.dealing));
      expect((botByName('net:$net', 1) as NetPlayer).weights, same(a.net));
    });

    test('with bad files or numbers is no bot, and the error names it', () {
      final noNet = '${dir.path}/no-net.bin';
      File(noNet).writeAsStringSync('hello');
      for (final name in [
        'net-search:', 'net-search:$net', 'net-search:$net:', //
        'net-search::$dealing', 'net-search:$net:40',
        'net-search:$net:${dir.path}/missing.bin',
        'net-search:$noNet:$dealing', 'net-search:$net:$noNet',
        // Each has the other's sizes.
        'net-search:$dealing:$net',
        'net-search:$net:$net',
        'net-search:$net:$dealing:', 'net-search:$net:$dealing:x',
        'net-search:$net:$dealing:1', 'net-search:$net:$dealing:-4',
        'net-search:$net:$dealing:40:', 'net-search:$net:$dealing:40:x',
        'net-search:$net:$dealing:40:39', 'net-search:$net:$dealing:40:80:2',
      ]) {
        expect(isBotName(name), isFalse, reason: name);
        expect(
          () => botByName(name, 1),
          throwsA(
            isA<ArgumentError>()
                .having((e) => e.invalidValue, 'value', name)
                .having((e) => '$e', 'text', contains('no such bot')),
          ),
          reason: name,
        );
      }
    });

    test('is in the help', () {
      expect(
        botNamesHelp,
        contains('net-search:<weights>:<dealing weights>[:deals[:most deals]]'),
      );
    });
  });
}
