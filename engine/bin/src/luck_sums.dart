import 'dart:math';

/// The luck of a match's first player in one game, in chances to win: of the deals, of its own draws and of the other's.
typedef GameLuck = ({int game, int seed, bool won, double deal, double own, double theirs});

Map<String, Object> luckToJson(GameLuck x) => {'game': x.game, 'seed': x.seed, 'won': x.won, 'deal': x.deal, 'own': x.own, 'theirs': x.theirs};
GameLuck luckFromJson(Map<String, dynamic> j) => (
  game: j['game'] as int, seed: j['seed'] as int, won: j['won'] as bool, deal: (j['deal'] as num).toDouble(),
  own: (j['own'] as num).toDouble(), theirs: (j['theirs'] as num).toDouble(),
);

typedef Estimate = ({double mean, double error});

Estimate estimate(List<double> x) {
  final mean = x.reduce((a, b) => a + b) / x.length;
  return (mean: mean, error: sqrt(x.fold(0.0, (t, v) => t + (v - mean) * (v - mean)) / (x.length - 1) / x.length));
}

/// [won] less [luck] times the share of it that leaves the least noise. The share comes from the other half of the
/// numbers, so that it cannot follow the luck it is used on.
({Estimate fair, double share}) withoutLuck(List<double> won, List<double> luck) {
  double share(int half) {
    final at = [for (var i = half; i < won.length; i += 2) i];
    final w = estimate([for (final i in at) won[i]]).mean, l = estimate([for (final i in at) luck[i]]).mean;
    final both = at.fold(0.0, (t, i) => t + (won[i] - w) * (luck[i] - l));
    final square = at.fold(0.0, (t, i) => t + (luck[i] - l) * (luck[i] - l));
    return square == 0 ? 0 : both / square;
  }

  final shares = [share(1), share(0)];
  return (fair: estimate([for (var i = 0; i < won.length; i++) won[i] - shares[i % 2] * luck[i]]), share: (shares[0] + shares[1]) / 2);
}

/// The two games of each deal, which are one number for the noise; a deal with one game only is left out.
Map<int, (GameLuck, GameLuck)> pairs(List<GameLuck> games) {
  final bySeed = <int, List<GameLuck>>{};
  for (final g in games) {
    (bySeed[g.seed] ??= []).add(g);
  }
  return {
    for (final s in bySeed.keys.toList()..sort())
      if (bySeed[s] case [final a, final b]) s: (a, b),
  };
}

double _won(GameLuck x) => x.won ? 1 : 0;
double _all(GameLuck x) => x.deal + x.own + x.theirs;
double _of((GameLuck, GameLuck) p, double Function(GameLuck) f) => (f(p.$1) + f(p.$2)) / 2;
String _show(Estimate e) => '${(100 * e.mean).toStringAsFixed(1)} ± ${(196 * e.error).toStringAsFixed(1)}';

void _print(List<double> won, List<double> luck) {
  final plain = estimate(won);
  final (:fair, :share) = withoutLuck(won, luck);
  print('plain: ${_show(plain)}%   without luck: ${_show(fair)}%   (${won.length} deals, 95%)');
  print('as good as ${pow(plain.error / fair.error, 2).toStringAsFixed(2)} times the games; ${(100 * share).round()}% of the luck taken out');
}

void printLuck(List<GameLuck> games) {
  final p = pairs(games).values.toList();
  _print([for (final x in p) _of(x, _won)], [for (final x in p) _of(x, _all)]);
  // Luck is 0 on average: further from 0 than about twice the ± would be a fault in this program.
  for (final (name, f) in [('deals', (GameLuck x) => x.deal), ('own draws', (GameLuck x) => x.own), ('their draws', (GameLuck x) => x.theirs)]) {
    print('luck of $name: ${_show(estimate([for (final x in p) _of(x, f)]))}%');
  }
}

void printDifference(List<GameLuck> a, List<GameLuck> b) {
  final x = pairs(a), y = pairs(b);
  final both = [for (final s in x.keys) if (y.containsKey(s)) s];
  _print(
    [for (final s in both) _of(x[s]!, _won) - _of(y[s]!, _won)],
    [for (final s in both) _of(x[s]!, _all) - _of(y[s]!, _all)],
  );
}
