import 'dart:async';

import 'package:flutter/foundation.dart';

import '../device/device_services.dart';
import 'model_catalog.dart';
import 'model_store.dart';

/// Where a catalog model stands on this phone.
sealed class ModelState {
  const ModelState();
}

class NotDownloaded extends ModelState {
  const NotDownloaded();
}

class Installed extends ModelState {
  const Installed();
}

class Downloading extends ModelState {
  const Downloading(this.fraction);

  /// 0–1.
  final double fraction;
}

class Failed extends ModelState {
  const Failed(this.message);

  final String message;
}

/// Being deleted, which may wait for its download to stop.
class Deleting extends ModelState {
  const Deleting();
}

/// The models' states, shared by Home and the Models screen, and the
/// downloads in progress. Downloads outlive the screen that started them;
/// the screen stays awake while any runs.
class ModelDownloads extends ChangeNotifier {
  ModelDownloads({
    required this.store,
    required this.catalog,
    required this.device,
  });

  final ModelStore store;

  /// The models whose states are kept.
  final ModelCatalog catalog;

  /// Kept awake while a download runs.
  final Wakelock device;

  Set<String> _installed = {};
  final _downloading = <String, double>{};
  final _failed = <String, String>{};
  final _running = <String, StreamSubscription<double>>{};

  /// The deletes in progress.
  final _deleting = <String, Future<void>>{};

  /// Ids of the installed models.
  Set<String> get installed => Set.unmodifiable(_installed);

  ModelState stateOf(ModelInfo m) {
    if (_deleting.containsKey(m.id)) return const Deleting();
    final fraction = _downloading[m.id];
    if (fraction != null) return Downloading(fraction);
    final failed = _failed[m.id];
    if (failed != null) return Failed(failed);
    return _installed.contains(m.id)
        ? const Installed()
        : const NotDownloaded();
  }

  /// Lists the local models folder again, then reads which models are
  /// installed from the store.
  Future<void> refresh() async {
    await catalog.loadLocal();
    _installed = await store.installed(catalog.models);
    notifyListeners();
  }

  /// Starts downloading [m]; ignored while it already downloads or is being
  /// deleted.
  void download(ModelInfo m) {
    if (_downloading.containsKey(m.id) || _deleting.containsKey(m.id)) return;
    _failed.remove(m.id);
    _downloading[m.id] = 0;
    if (_downloading.length == 1) unawaited(device.keepAwake(true));
    notifyListeners();
    _running[m.id] = store
        .download(m)
        .listen(
          (f) {
            _downloading[m.id] = f.clamp(0, 1).toDouble();
            notifyListeners();
          },
          onError: (Object e) {
            _failed[m.id] = '$e';
          },
          onDone: () async {
            _running.remove(m.id);
            _stopped(m);
            await refresh();
          },
          cancelOnError: false,
        );
  }

  /// [m] no longer downloads.
  void _stopped(ModelInfo m) {
    if (_downloading.remove(m.id) != null && _downloading.isEmpty) {
      unawaited(device.keepAwake(false));
    }
  }

  /// Cancels a running download of [m], removes its file and, for a model
  /// the user added, its catalog entry. While [m] is being deleted, another
  /// call only waits for that.
  Future<void> delete(ModelInfo m) {
    if (_deleting[m.id] case final deleting?) return deleting;
    final deleting = _delete(m).whenComplete(() {
      unawaited(_deleting.remove(m.id));
      // Also when the delete failed, so that it can be tried again.
      notifyListeners();
    });
    _deleting[m.id] = deleting;
    notifyListeners();
    return deleting;
  }

  Future<void> _delete(ModelInfo m) async {
    final running = _running.remove(m.id);
    if (running != null) {
      _stopped(m);
      // Waits for the store to stop writing, so the delete cannot race it.
      await running.cancel();
    }
    await store.delete(m);
    _failed.remove(m.id);
    if (catalog.isAdded(m)) await catalog.remove(m);
    await refresh();
  }
}
