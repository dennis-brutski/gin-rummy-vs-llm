import 'bot_catalog.dart';
import 'model_catalog.dart';
import 'opponent.dart';

/// An opponent and whether it can play now; a model that is not installed
/// must be downloaded first.
typedef RosterEntry = ({Opponent opponent, bool installed});

/// Every opponent there is: the built-in bots, always installed, then the
/// models of [catalog], of which those with an id in [installed] are.
List<RosterEntry> opponentRoster(ModelCatalog catalog, Set<String> installed) =>
    [
      for (final b in builtInBots) (opponent: b, installed: true),
      for (final m in catalog.models)
        (opponent: m, installed: installed.contains(m.id)),
    ];
