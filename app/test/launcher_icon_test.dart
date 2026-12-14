// The Android launcher icon: vector drawables under android/app/src/main/res/, read as text.
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

const _res = 'android/app/src/main/res';

String _read(String path) => File('$_res/$path').readAsStringSync();

void main() {
  test('no launcher PNG is left in res', () {
    final pngs = Directory(_res)
        .listSync(recursive: true)
        .where((f) => f.path.endsWith('ic_launcher.png'));
    expect(pngs, isEmpty);
  });

  test('background colour is the ground colour', () {
    expect(
      _read('values/ic_launcher_background.xml'),
      matches(RegExp(r'<color name="ic_launcher_background">#0E1A16</color>', caseSensitive: false)),
    );
  });

  test('adaptive icon has background, foreground and monochrome layers', () {
    final xml = _read('mipmap-anydpi-v26/ic_launcher.xml');
    expect(xml, contains('<adaptive-icon'));
    expect(xml, matches(RegExp(r'<background\s+android:drawable="@color/ic_launcher_background"')));
    expect(xml, matches(RegExp(r'<foreground\s+android:drawable="@drawable/ic_launcher_foreground"')));
    expect(xml, matches(RegExp(r'<monochrome\s+android:drawable="@drawable/ic_launcher_monochrome"')));
  });

  test('API 24-25 icon layers the foreground over the background colour', () {
    final xml = _read('mipmap-anydpi/ic_launcher.xml');
    expect(xml, contains('<layer-list'));
    final background = xml.indexOf('android:drawable="@color/ic_launcher_background"');
    final foreground = xml.indexOf('android:drawable="@drawable/ic_launcher_foreground"');
    expect(background, isNonNegative);
    expect(foreground, greaterThan(background));
  });

  test('manifest keeps the icon and label, with no round icon', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android:icon="@mipmap/ic_launcher"'));
    expect(manifest, contains('android:label="Gin vs AI"'));
    expect(manifest, isNot(contains('roundIcon')));
  });

  for (final name in ['ic_launcher_foreground', 'ic_launcher_monochrome']) {
    test('$name is a 108 dp vector', () {
      final xml = _read('drawable/$name.xml');
      expect(xml, contains('<vector'));
      expect(xml, contains('android:width="108dp"'));
      expect(xml, contains('android:height="108dp"'));
      expect(xml, contains('android:viewportWidth="108"'));
      expect(xml, contains('android:viewportHeight="108"'));
    });

    test('$name stays inside the 66 dp safe zone', () {
      for (final path in _paths(_read('drawable/$name.xml'))) {
        final halfStroke = path.strokeColor == null ? 0.0 : path.strokeWidth / 2;
        for (final p in path.controlPoints.map(path.toWorld)) {
          final d = sqrt(pow(p.x - 54, 2) + pow(p.y - 54, 2)) + halfStroke;
          expect(d, lessThanOrEqualTo(33), reason: '${path.data} at $p');
        }
      }
    });
  }

  group('foreground', () {
    late List<_VectorPath> paths;
    setUp(() => paths = _paths(_read('drawable/ic_launcher_foreground.xml')));

    test('uses exactly the six colours of the design', () {
      final colours = {
        for (final p in paths) ...[?p.fillColor, ?p.strokeColor],
      }.map((c) => c.toUpperCase()).toSet();
      expect(colours, {'#1E4B52', '#7FC8D8', '#E8B04B', '#F7F4EC', '#0E1A16', '#C8323C'});
    });

    test('draws the AI card face down, then your card face up with a heart', () {
      final shapes = [
        for (final p in paths)
          [
            p.rotations.map((r) => '${r.angle} ${r.pivot.x} ${r.pivot.y}').join(','),
            p.fillColor?.toUpperCase(),
            p.strokeColor?.toUpperCase(),
            if (p.strokeColor != null) p.strokeWidth,
            if (p.strokeColor != null) p.strokeLineCap,
            p.bounds.map((v) => (v * 100).round() / 100).toList(),
          ],
      ];
      expect(shapes, [
        ['12.0 63.0 51.0', '#1E4B52', '#7FC8D8', 1.2, null, [50, 32, 76, 70]],
        ['12.0 63.0 51.0', null, '#E8B04B', 1.1, 'round', [54.5, 41.5, 71.5, 59.5]],
        ['12.0 63.0 51.0', '#E8B04B', null, [57, 44, 69, 57]],
        ['12.0 63.0 51.0', '#1E4B52', null, [60.5, 47.5, 65.5, 53.5]],
        ['-10.0 45.0 55.0', '#F7F4EC', '#0E1A16', 1.2, null, [32, 36, 58, 74]],
        ['-10.0 45.0 55.0', '#C8323C', null, [38, 48.23, 52, 60.83]],
      ]);
    });
  });

  group('monochrome', () {
    late List<_VectorPath> paths;
    setUp(() => paths = _paths(_read('drawable/ic_launcher_monochrome.xml')));

    _Point inBack(double x, double y) => _rotate(_Point(x, y), 12, const _Point(63, 51));
    _Point inFront(double x, double y) => _rotate(_Point(x, y), -10, const _Point(45, 55));
    bool filled(_Point p) => paths.any((path) => path.fills(p));

    test('uses one colour, filled even-odd', () {
      expect(paths, hasLength(2));
      for (final p in paths) {
        expect(p.fillColor, '#000000');
        expect(p.strokeColor, isNull);
        expect(p.fillType, 'evenOdd');
      }
    });

    test('shows both cards', () {
      expect(filled(inFront(36, 40)), isTrue, reason: 'your card');
      expect(filled(inFront(36, 70)), isTrue, reason: 'your card');
      expect(filled(inBack(72, 36)), isTrue, reason: 'the AI card');
      expect(filled(inBack(72, 66)), isTrue, reason: 'the AI card');
    });

    test('leaves the heart and the chip as holes', () {
      expect(filled(inFront(45, 55)), isFalse, reason: 'heart');
      expect(filled(inFront(41, 52)), isFalse, reason: 'heart');
      expect(filled(inBack(67.5, 45.5)), isFalse, reason: 'chip');
      expect(filled(inBack(67.5, 55.5)), isFalse, reason: 'chip');
    });

    test('leaves a gap along your card where it overlaps the AI card', () {
      expect(filled(inFront(58.75, 68)), isFalse, reason: 'inside the gap');
      expect(filled(inFront(61, 68)), isTrue, reason: 'beyond the gap');
      final back = paths.firstWhere((p) => p.rotations.single.angle == 12);
      for (final p in back.samples.map(back.toWorld)) {
        expect(_distanceToFrontCard(p), greaterThanOrEqualTo(1.4), reason: '$p');
      }
    });
  });
}

/// Distance from [p] (world) to your card: a 26 × 38 rect at (32, 36) with corner radius 3.5, turned -10° about (45, 55).
double _distanceToFrontCard(_Point p) {
  final q = _rotate(p, 10, const _Point(45, 55));
  final dx = max(max(35.5 - q.x, q.x - 54.5), 0.0);
  final dy = max(max(39.5 - q.y, q.y - 70.5), 0.0);
  return sqrt(dx * dx + dy * dy) - 3.5;
}

class _Point {
  const _Point(this.x, this.y);
  final double x;
  final double y;
  @override
  String toString() => '(${x.toStringAsFixed(2)}, ${y.toStringAsFixed(2)})';
}

/// Turns [p] by [degrees] clockwise (y points down) about [pivot], as SVG `rotate` and VectorDrawable `rotation` do.
_Point _rotate(_Point p, double degrees, _Point pivot) {
  final a = degrees * pi / 180;
  final dx = p.x - pivot.x, dy = p.y - pivot.y;
  return _Point(pivot.x + dx * cos(a) - dy * sin(a), pivot.y + dx * sin(a) + dy * cos(a));
}

class _Rotation {
  const _Rotation(this.angle, this.pivot);
  final double angle;
  final _Point pivot;
}

class _VectorPath {
  _VectorPath(this.attrs, this.rotations) {
    _parse(data);
  }

  final Map<String, String> attrs;

  /// Group rotations, outermost first.
  final List<_Rotation> rotations;
  final List<_Point> controlPoints = [];
  final List<List<_Point>> subpaths = [];

  String get data => attrs['pathData']!;
  String? get fillColor => attrs['fillColor'];
  String? get strokeColor => attrs['strokeColor'];
  double get strokeWidth => double.parse(attrs['strokeWidth'] ?? '0');
  String? get strokeLineCap => attrs['strokeLineCap'];
  String get fillType => attrs['fillType'] ?? 'nonZero';
  Iterable<_Point> get samples => subpaths.expand((s) => s);

  List<double> get bounds => [
    controlPoints.map((p) => p.x).reduce(min),
    controlPoints.map((p) => p.y).reduce(min),
    controlPoints.map((p) => p.x).reduce(max),
    controlPoints.map((p) => p.y).reduce(max),
  ];

  _Point toWorld(_Point p) =>
      rotations.reversed.fold(p, (q, r) => _rotate(q, r.angle, r.pivot));

  /// Even-odd fill test of world point [p] against the path, curves sampled.
  bool fills(_Point p) {
    var inside = false;
    for (final s in subpaths) {
      final poly = s.map(toWorld).toList();
      for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
        final a = poly[i], b = poly[j];
        if ((a.y > p.y) != (b.y > p.y) &&
            p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x) {
          inside = !inside;
        }
      }
    }
    return inside;
  }

  /// Absolute M, L, H, V, C and Z only.
  void _parse(String d) {
    final tokens = RegExp(r'[A-Za-z]|-?(?:\d+\.?\d*|\.\d+)').allMatches(d).map((m) => m[0]!).toList();
    var i = 0;
    double num() => double.parse(tokens[i++]);
    var current = const _Point(0, 0);
    List<_Point>? sub;
    String? command;
    void add(_Point p) {
      controlPoints.add(p);
      sub!.add(p);
      current = p;
    }

    while (i < tokens.length) {
      if (RegExp(r'[A-Za-z]').hasMatch(tokens[i])) command = tokens[i++];
      switch (command) {
        case 'M':
          sub = [];
          subpaths.add(sub);
          add(_Point(num(), num()));
          command = 'L';
        case 'L':
          add(_Point(num(), num()));
        case 'H':
          add(_Point(num(), current.y));
        case 'V':
          add(_Point(current.x, num()));
        case 'C':
          final p0 = current;
          final p1 = _Point(num(), num()), p2 = _Point(num(), num()), p3 = _Point(num(), num());
          controlPoints.addAll([p1, p2]);
          for (var k = 1; k < 10; k++) {
            final t = k / 10, u = 1 - t;
            double at(double a, double b, double c, double e) =>
                u * u * u * a + 3 * u * u * t * b + 3 * u * t * t * c + t * t * t * e;
            sub!.add(_Point(at(p0.x, p1.x, p2.x, p3.x), at(p0.y, p1.y, p2.y, p3.y)));
          }
          add(p3);
        case 'Z':
          sub = null;
        default:
          fail('unsupported path command $command in $d');
      }
    }
  }
}

/// The `<path>` elements of a vector drawable, with the rotations of their enclosing groups.
List<_VectorPath> _paths(String xml) {
  final groups = <_Rotation?>[];
  final paths = <_VectorPath>[];
  for (final m in RegExp(r'<(/?)(group|path|clip-path)\b([^>]*?)(/?)>').allMatches(xml)) {
    final attrs = {
      for (final a in RegExp(r'android:(\w+)="([^"]*)"').allMatches(m[3]!)) a[1]!: a[2]!,
    };
    if (m[2] == 'group') {
      if (m[1] == '/') {
        groups.removeLast();
      } else if (m[4] != '/') {
        groups.add(attrs.containsKey('rotation')
            ? _Rotation(
                double.parse(attrs['rotation']!),
                _Point(double.parse(attrs['pivotX'] ?? '0'), double.parse(attrs['pivotY'] ?? '0')),
              )
            : null);
      }
    } else if (m[2] == 'path') {
      paths.add(_VectorPath(attrs, groups.nonNulls.toList()));
    } else {
      fail('clip-path is not expected');
    }
  }
  return paths;
}
