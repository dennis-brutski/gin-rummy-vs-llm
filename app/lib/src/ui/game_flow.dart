import 'dart:async';

import 'package:gin_engine/gin_engine.dart' show Phase;
import 'package:material_ui/material_ui.dart';

import '../game/game_controller.dart';
import '../models/model_catalog.dart';
import 'hand_result_screen.dart';

/// A game that is played or watched: [screen], the hand result pushed over it
/// when a hand ends, and back. Owns [controller] and disposes it when the game
/// is left.
class GameFlow extends StatefulWidget {
  const GameFlow({
    super.key,
    required this.controller,
    required this.catalog,
    required this.screen,
    this.autoContinue,
  });

  final GameController controller;

  /// Names the seats on the hand result.
  final ModelCatalog catalog;

  /// Shows [controller]'s game while a hand is in play.
  final Widget screen;

  /// Deals the next hand by itself after this time, unless the game is over,
  /// or is paused when the hand ends or when the time is up. Null waits for
  /// `Next hand`.
  final Duration? autoContinue;

  @override
  State<GameFlow> createState() => _GameFlowState();
}

class _GameFlowState extends State<GameFlow> {
  GameController get _c => widget.controller;

  /// The last hand whose end was noticed.
  int? _handOverSeenFor;
  bool _resultOpen = false;
  Timer? _autoTimer;

  @override
  void initState() {
    super.initState();
    _c.addListener(_checkHandOver);
    // A restored game may already be at the end of a hand; a route cannot be
    // pushed during the build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkHandOver();
    });
  }

  @override
  void didUpdateWidget(GameFlow old) {
    super.didUpdateWidget(old);
    if (old.controller == _c) return;
    _autoTimer?.cancel();
    old.controller.removeListener(_checkHandOver);
    old.controller.dispose();
    _handOverSeenFor = null;
    _c.addListener(_checkHandOver);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_resultOpen) _closeResult(Navigator.of(context));
      _checkHandOver();
    });
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _c.removeListener(_checkHandOver);
    _c.dispose();
    super.dispose();
  }

  void _checkHandOver() {
    final s = _c.state;
    final over = s.phase == Phase.handOver || s.phase == Phase.gameOver;
    if (!over || _handOverSeenFor == s.handNo) return;
    _handOverSeenFor = s.handNo;
    // Play goes on while the screen slides out; a result must not come up
    // over the page it leaves for.
    if (ModalRoute.of(context)?.isActive ?? true) _showResult();
  }

  void _showResult() {
    final c = _c;
    final nav = Navigator.of(context);
    _resultOpen = true;
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          // System back must not leave the game with no way to the next
          // hand: the result is left only through its own buttons.
          builder: (_) => PopScope(
            canPop: false,
            child: HandResultScreen(
              controller: c,
              catalog: widget.catalog,
              onNext: () => _next(nav),
              onHome: () {
                _resultOpen = false;
                _autoTimer?.cancel();
                nav.popUntil((r) => r.isFirst);
              },
            ),
          ),
        ),
      ),
    );
    final delay = widget.autoContinue;
    if (delay == null || c.paused || c.state.phase == Phase.gameOver) return;
    _autoTimer = Timer(delay, () {
      if (!c.paused) _next(nav);
    });
  }

  /// Leaves the hand result for the next hand, once.
  void _next(NavigatorState nav) {
    if (!_resultOpen) return;
    _closeResult(nav);
    unawaited(_c.nextHand());
  }

  void _closeResult(NavigatorState nav) {
    _resultOpen = false;
    _autoTimer?.cancel();
    nav.pop();
  }

  @override
  Widget build(BuildContext context) => widget.screen;
}
