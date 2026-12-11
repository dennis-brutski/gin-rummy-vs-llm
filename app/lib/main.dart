import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'src/game/game_controller.dart';
import 'src/game/game_store.dart';
import 'src/game/human_player.dart';
import 'src/ui/game_flow.dart';
import 'src/ui/home_screen.dart';
import 'src/ui/theme.dart';

void main() {
  runApp(const GinApp());
}

/// The app: a minimal Home whose `New game` plays the Bot.
///
/// [bot] plays the Bot seat (default [GreedyPlayer]); [seed] fixes the deal
/// of every new game (default random). Both are for tests.
class GinApp extends StatelessWidget {
  const GinApp({super.key, this.bot, this.seed});

  final Player? bot;
  final int? seed;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Gin vs LLM',
      theme: buildTheme(),
      themeMode: ThemeMode.dark,
      home: Builder(
        builder: (context) => HomeScreen(
          onPlayBot: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => GameFlow(controller: _newBotGame()),
            ),
          ),
        ),
      ),
    );
  }

  GameController _newBotGame() => GameController(
    seats: [
      SeatInfo(name: 'You', kind: 'human', player: HumanPlayer()),
      SeatInfo(name: 'Bot', kind: 'bot', player: bot ?? GreedyPlayer()),
    ],
    seed: seed ?? Random().nextInt(1 << 31),
    store: MemoryGameStore(),
  );
}
