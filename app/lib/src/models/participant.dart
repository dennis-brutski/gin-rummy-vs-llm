import 'package:gin_llm/gin_llm.dart' show AnswerMode;

import 'bot_catalog.dart';
import 'model_catalog.dart';
import 'opponent.dart';

/// The player types in the log's game lines. Other tools write the log too, so
/// a line read may have others.
abstract final class PlayerType {
  static const human = 'human';
  static const bot = 'bot';
  static const localModel = 'local_llm';
}

/// Who sits in a seat: the human, a bot or a model.
sealed class Participant {
  const Participant();

  /// Who plays when [opponent] is picked.
  factory Participant.of(Opponent opponent) => switch (opponent) {
    BotInfo() => BotParticipant(opponent),
    ModelInfo() => ModelParticipant(opponent.id, opponent),
    _ => throw ArgumentError.value(opponent, 'opponent', 'no bot or model'),
  };

  /// Who a saved game names by [id]. An id that is neither the human's nor a
  /// bot's is a model's, also when the model is no longer in [catalog].
  factory Participant.fromId(String id, ModelCatalog catalog) {
    if (id == human.id) return human;
    final bot = botById(id);
    return bot != null
        ? BotParticipant(bot)
        : ModelParticipant(id, catalog.byId(id));
  }

  static const Participant human = HumanParticipant();

  /// Names it in saved games.
  String get id;

  /// What screens call it.
  String get label;

  /// Its [PlayerType] in the log's game line.
  String get logType;

  /// What the log's game line calls it: a model's id, otherwise the label.
  String get logName => label;

  /// The network of a bot, for the log's game line; null for the human and for
  /// models.
  String? get network => null;

  bool get isHuman => false;

  /// Whether it can say why it moved; only models can.
  bool get givesReasons => false;

  /// Whether it is a model that never gives a reason when the app's answer
  /// mode is [appMode].
  bool playsWithoutReasons(AnswerMode appMode) => false;
}

final class HumanParticipant extends Participant {
  const HumanParticipant();

  @override
  String get id => 'human';

  @override
  String get label => 'You';

  @override
  String get logType => PlayerType.human;

  @override
  bool get isHuman => true;
}

final class BotParticipant extends Participant {
  const BotParticipant(this.bot);

  final BotInfo bot;

  @override
  String get id => bot.id;

  @override
  String get label => bot.label;

  @override
  String get logType => PlayerType.bot;

  @override
  String get network => bot.network;
}

final class ModelParticipant extends Participant {
  const ModelParticipant(this.id, this.model);

  @override
  final String id;

  /// Null when it is no longer in the catalog.
  final ModelInfo? model;

  @override
  String get label => model?.label ?? id;

  @override
  String get logType => PlayerType.localModel;

  @override
  String get logName => id;

  @override
  bool get givesReasons => true;

  @override
  bool playsWithoutReasons(AnswerMode appMode) =>
      model?.playsWithoutReasons(appMode) ?? false;
}
