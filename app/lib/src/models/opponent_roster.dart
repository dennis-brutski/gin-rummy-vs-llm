import 'package:flutter/foundation.dart';
import 'package:gin_llm/gin_llm.dart' show AnswerMode;

import 'bot_catalog.dart';
import 'model_catalog.dart';
import 'model_downloads.dart';
import 'opponent.dart';

/// A model and whether it can play now; one that is not installed must be
/// downloaded first.
typedef RosterModel = ({ModelInfo model, bool installed});

/// Who can be picked to play. Always answers for the downloads, the catalog
/// and the answer mode as they are now, and tells its listeners when the
/// downloads or the catalog change.
class OpponentRoster implements Listenable {
  /// [mode] gives the app's answer mode.
  OpponentRoster({
    required this._downloads,
    required this._catalog,
    required this._mode,
  });

  final ModelDownloads _downloads;
  final ModelCatalog _catalog;
  final AnswerMode Function() _mode;
  late final _changes = Listenable.merge([_downloads, _catalog]);

  /// The built-in bots, which can always play.
  List<BotInfo> get bots => builtInBots;

  /// Every model of the catalog.
  List<RosterModel> get models {
    final installed = _downloads.installed;
    return [
      for (final m in _catalog.models)
        (model: m, installed: installed.contains(m.id)),
    ];
  }

  List<ModelInfo> get installedModels => [
    for (final (:model, :installed) in models)
      if (installed) model,
  ];

  /// Whether [o] is a bot or an installed model.
  bool canPlay(Opponent o) => _current(o) != null;

  /// The line on what [o] is, shown where an opponent is picked; says so when
  /// it is a model that plays without reasons.
  String detail(Opponent o) => opponentDetail(o, _mode());

  /// Who plays a match in seat 1 and seat 2 when the user picked [first] and
  /// [second] (null: no pick): the pick unless it is no longer installed, else
  /// the first installed model for seat 1 and the second for seat 2, or the
  /// Level 1 bot without one.
  (Opponent, Opponent) matchPlayers(Opponent? first, Opponent? second) =>
      (_matchPlayer(0, first), _matchPlayer(1, second));

  Opponent _matchPlayer(int seat, Opponent? pick) =>
      (pick == null ? null : _current(pick)) ??
      installedModels.elementAtOrNull(seat) ??
      level1Bot;

  /// The one with [o]'s id among those who can play now, or null.
  Opponent? _current(Opponent o) {
    for (final Opponent now in [...bots, ...installedModels]) {
      if (now.id == o.id) return now;
    }
    return null;
  }

  @override
  void addListener(VoidCallback listener) => _changes.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _changes.removeListener(listener);
}
