import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

void main() {
  test('wilson 50/100', () {
    final w = wilson(50, 100);
    expect(w.lo, closeTo(0.404, 0.001));
    expect(w.hi, closeTo(0.596, 0.001));
  });
  test('wilson edges', () {
    expect(wilson(0, 10).lo, 0);
    expect(wilson(10, 10).hi, closeTo(1, 1e-9));
  });
}
