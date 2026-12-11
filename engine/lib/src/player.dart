import 'actions.dart';
import 'view.dart';

/// A player's choice, with an optional reason and free-form metadata.
final class Decision {
  const Decision(this.action, {this.reason, this.meta = const {}});

  final Action action;
  final String? reason;
  final Map<String, Object?> meta;
}

/// Anything that plays a seat: a bot, an LLM, a human.
abstract interface class Player {
  String get name;

  /// One of [legal], chosen from what [view] shows.
  Future<Decision> decide(PlayerView view, List<Action> legal);
}
