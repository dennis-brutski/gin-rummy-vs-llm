import 'dart:isolate';

/// `item(0)` to `item(n - 1)` in order, worked out across [jobs] isolates.
Future<List<T>> spread<T>(
  int jobs,
  int n,
  Future<T> Function(int i) item,
) async {
  final parts = await Future.wait([
    for (var job = 0; job < jobs; job++)
      Isolate.run(
        () async => [for (var i = job; i < n; i += jobs) await item(i)],
      ),
  ]);
  return [for (var i = 0; i < n; i++) parts[i % jobs][i ~/ jobs]];
}
