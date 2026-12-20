"""Adds up the lines of engine/bin/guess_test.dart and prints the comparison."""
import json, sys
t = {}
for l in open(sys.argv[1]):
    for k, v in json.loads(l).items(): t[k] = t.get(k, 0) + v
n, d = t['positions'], t['positions'] * 30
print(f"{n} positions, {t['turns'] / n:.1f} opponent turns on average, real deadwood {t['real deadwood'] / d:.1f}")
print(f"{'':14}{'cards right':>12}{'deadwood':>10}{'log chance':>12}")
for w in ('random', 'today', 'net', 'net+surprise'):
    log = f"{t[w + ' log'] / n:+.2f}" if w + ' log' in t else '0'
    print(f"{w:14}{100 * t[w + ' hits'] / d:11.1f}%{t[w + ' deadwood'] / d:10.1f}{log:>12}")
