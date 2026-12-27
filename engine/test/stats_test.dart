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

  group('dealInterval', () {
    test('is 1.96 standard errors around the mean', () {
      final i = dealInterval([1, .5, .5, 0]);
      expect(i.lo, closeTo(0.5 - 0.400, 0.0005));
      expect(i.hi, closeTo(0.5 + 0.400, 0.0005));
    });
    test('stays between 0 and 1', () {
      expect(dealInterval([1, 1, 1, .5]).hi, 1);
      expect(dealInterval([0, 0, 0, .5]).lo, 0);
    });
    test('is not zero wide for one deal or deals that all end alike', () {
      expect(dealInterval([1]), wilson(1, 1));
      expect(dealInterval([1, 1, 1]), wilson(3, 3));
      expect(dealInterval([1]).lo, lessThan(1));
      expect(dealInterval([1, 1, 1]).lo, lessThan(1));
      final split = dealInterval([.5, .5, .5]);
      expect(split.lo, lessThan(.5));
      expect(split.lo + split.hi, closeTo(1, 1e-9));
    });
  });
}
