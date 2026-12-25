import 'dart:async';

import 'package:gin_app/src/game/game_store.dart';

/// A [MemoryGameStore] whose [save] and [addFinished] wait for [gate] before
/// they write, and fail when it does; without a gate they write at once.
class GatedGameStore extends MemoryGameStore {
  Completer<void>? gate;

  @override
  Future<void> save(SavedGame g) async {
    await gate?.future;
    return super.save(g);
  }

  @override
  Future<void> addFinished(SavedGame g) async {
    await gate?.future;
    return super.addFinished(g);
  }
}
