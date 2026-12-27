import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/human_player.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/participant.dart';
import 'package:gin_engine/gin_engine.dart';

import 'memory_added_models_file.dart';

/// Your seat; [player] moves in it, by default whoever holds the phone.
SeatInfo humanSeat([Player? player]) =>
    SeatInfo(participant: Participant.human, player: player ?? HumanPlayer());

/// The Level 1 bot's seat; [player] moves in it, by default as Greedy, which
/// needs no weights.
SeatInfo level1Seat([Player? player]) => SeatInfo(
  participant: const BotParticipant(level1Bot),
  player: player ?? GreedyPlayer(),
);

/// The seat of the built-in bot or model with [id]; [player] moves in it.
SeatInfo seatOf(String id, Player player) => SeatInfo(
  participant: Participant.fromId(id, builtInCatalog()),
  player: player,
);
