import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../game/game_controller.dart';
import 'hand_result_screen.dart';
import 'table_screen.dart';

/// A game from the table's point of view: the table, the hand result pushed
/// over it when a hand ends, and back. Owns [controller] and disposes it when
/// the game is left.
class GameFlow extends StatefulWidget {
  const GameFlow({
    super.key,
    required this.controller,
    this.showReasoningLive = false,
  });

  final GameController controller;

  /// Show the AI's reason on the table during the hand.
  final bool showReasoningLive;

  @override
  State<GameFlow> createState() => _GameFlowState();
}

class _GameFlowState extends State<GameFlow> {
  GameController get _c => widget.controller;

  void _handOver() {
    final nav = Navigator.of(context);
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          // System back must not leave the table with no way to the next
          // hand: the result is left only through its own buttons.
          builder: (_) => PopScope(
            canPop: false,
            child: HandResultScreen(
              controller: _c,
              onNext: () {
                nav.pop();
                unawaited(_c.nextHand());
              },
              onHome: () => nav.popUntil((r) => r.isFirst),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TableScreen(
    controller: _c,
    showReasoningLive: widget.showReasoningLive,
    onHandOver: _handOver,
  );
}
