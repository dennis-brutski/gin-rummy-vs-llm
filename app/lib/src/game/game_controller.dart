import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/gin_engine.dart' as engine show nextHand;

import 'game_store.dart';
import 'human_player.dart';

/// Who plays a seat.
class SeatInfo {
  const SeatInfo({
    required this.name,
    required this.kind,
    required this.player,
  });

  final String name;

  /// `human`, `bot` or `llm`; an `llm` seat is saved under its [name] (the
  /// model id).
  final String kind;
  final Player player;
}

/// Runs one game: asks each seat's [Player] in turn, applies its action,
/// saves after every action and tells listeners what changed.
class GameController extends ChangeNotifier {
  GameController({
    required List<SeatInfo> seats,
    required int seed,
    required GameStore store,
    List<String> replay = const [],
    this._onDecision,
    this._onGameEnd,
  }) : seats = List.unmodifiable(seats),
       _seed = seed,
       _store = store {
    final restored = replay.isEmpty ? null : replaySteps(seed, replay);
    if (restored != null) {
      _state = restored.last.state;
      _actions.addAll(replay);
      for (final step in restored) {
        _keepHandResult(step.state);
      }
    } else {
      _state = newGame(seed);
      if (replay.isNotEmpty) {
        restoreFailed = true;
        unawaited(store.clear());
      }
    }
  }

  final List<SeatInfo> seats;
  final int _seed;
  final GameStore _store;
  final void Function(
    GameState before,
    int seat,
    List<Action> legal,
    Decision d,
  )?
  _onDecision;

  /// Called once, when the game is over.
  final void Function(GameRecord record)? _onGameEnd;

  late GameState _state;
  final _actions = <String>[];
  final _handResults = <HandResult>[];

  /// True when the saved game handed in as `replay` no longer replays and a
  /// fresh game was started instead.
  bool restoreFailed = false;

  int? _thinkingSeat;
  Duration _thinkingFor = Duration.zero;
  Timer? _thinkingTimer;
  Timer? _waitTimer;
  Completer<void>? _waitDone;
  List<Action> _humanLegal = const [];
  Future<Decision>? _humanAsk;
  final _lastDecision = <int, Decision>{};
  final _handDecisions = <Decision>[];
  final _decisions = <({int seat, Decision decision})>[];
  bool _paused = false;
  double _speed = 1;
  bool _running = false;
  bool _lastWasBot = false;
  bool _disposed = false;

  GameState get state => _state;
  int? get thinkingSeat => _thinkingSeat;
  Duration get thinkingFor => _thinkingFor;

  /// The actions the human may tap now; empty unless they are to move.
  List<Action> get humanLegal => _humanLegal;
  Map<int, Decision> get lastDecision => Map.unmodifiable(_lastDecision);

  /// This hand's decisions, in order.
  List<Decision> get handDecisions => List.unmodifiable(_handDecisions);

  /// Every decision since this controller started, with its seat, in order
  /// (a restored game's earlier moves are not among them).
  List<({int seat, Decision decision})> get decisions =>
      List.unmodifiable(_decisions);

  /// The result of the hand just finished; null while a hand is in play.
  HandResult? get lastHandResult => _handOver ? _state.lastHand : null;
  bool get paused => _paused;
  double get speed => _speed;

  bool get _handOver =>
      _state.phase == Phase.handOver || _state.phase == Phase.gameOver;

  bool _isHuman(int seat) => seats[seat].player is HumanPlayer;

  /// Plays until the hand is over, the game is paused or the human is asked.
  Future<void> start() async {
    if (_running || _disposed) return;
    _running = true;
    try {
      while (!_disposed && !_paused && !_handOver) {
        if (_isHuman(_state.turn)) {
          _askHuman();
          return;
        }
        if (_lastWasBot) {
          await _wait(Duration(milliseconds: (600 / _speed).round()));
          if (_disposed || _paused) return;
        }
        await _botTurn();
      }
    } finally {
      _running = false;
    }
  }

  /// The human's move; ignored unless [a] is in [humanLegal].
  void act(Action a) {
    if (!_humanLegal.contains(a)) return;
    _humanLegal = const [];
    (seats[_state.turn].player as HumanPlayer).submit(a);
  }

  /// Deals the next hand after a hand over and plays on.
  Future<void> nextHand() async {
    if (_state.phase != Phase.handOver || _disposed) return;
    _state = engine.nextHand(_state);
    _handDecisions.clear();
    _lastWasBot = false;
    _notify();
    await start();
  }

  void pause() {
    _paused = true;
    _notify();
  }

  void resume() {
    if (!_paused) return;
    _paused = false;
    _notify();
    unawaited(start());
  }

  /// One bot decision while paused; play goes on after it when [resume] was
  /// called meanwhile.
  Future<void> step() async {
    if (!_paused || _running || _disposed || _handOver) return;
    if (_isHuman(_state.turn)) return;
    _running = true;
    try {
      await _botTurn();
    } finally {
      _running = false;
    }
    if (!_paused) unawaited(start());
  }

  /// 1, 2 or 4: how fast bot moves follow each other.
  void setSpeed(double s) {
    if (!const [1.0, 2.0, 4.0].contains(s)) {
      throw ArgumentError.value(s, 'speed', 'must be 1, 2 or 4');
    }
    _speed = s;
    _notify();
  }

  void _askHuman() {
    final before = _state;
    final seat = before.turn;
    final legal = legalActions(before);
    final human = seats[seat].player as HumanPlayer;
    if (_humanAsk != null) return;
    _humanLegal = legal;
    _notify();
    final ask = human.decide(viewFor(before, seat), legal);
    _humanAsk = ask;
    ask.then((d) async {
      _humanAsk = null;
      if (_disposed) return;
      await _record(before, seat, legal, d);
      _lastWasBot = false;
      if (!_paused) await start();
    });
  }

  Future<void> _botTurn() async {
    final before = _state;
    final seat = before.turn;
    final legal = legalActions(before);
    _thinkingSeat = seat;
    _thinkingFor = Duration.zero;
    _thinkingTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      _thinkingFor += const Duration(milliseconds: 100);
      _notify();
    });
    _notify();
    final Decision d;
    try {
      d = await seats[seat].player.decide(viewFor(before, seat), legal);
    } finally {
      _thinkingTimer?.cancel();
      _thinkingTimer = null;
      _thinkingSeat = null;
    }
    if (_disposed) return;
    await _record(before, seat, legal, d);
    _lastWasBot = true;
  }

  Future<void> _record(
    GameState before,
    int seat,
    List<Action> legal,
    Decision d,
  ) async {
    if (!legal.contains(d.action)) {
      throw StateError(
        '${seats[seat].name} (seat $seat) played illegal "${d.action.id}"',
      );
    }
    _state = apply(before, d.action);
    _actions.add(d.action.id);
    _lastDecision[seat] = d;
    _handDecisions.add(d);
    _decisions.add((seat: seat, decision: d));
    _onDecision?.call(before, seat, legal, d);
    _keepHandResult(_state);
    if (_state.phase == Phase.gameOver) _onGameEnd?.call(_gameRecord());
    _notify();
    final saved = SavedGame(
      seed: _seed,
      players: [for (final s in seats) s.kind == 'llm' ? s.name : s.kind],
      actions: _actions,
    );
    if (_state.phase == Phase.gameOver) {
      await _store.addFinished(saved);
      await _store.clear();
    } else {
      await _store.save(saved);
    }
  }

  void _keepHandResult(GameState s) {
    if (s.phase == Phase.handOver || s.phase == Phase.gameOver) {
      _handResults.add(s.lastHand!);
    }
  }

  GameRecord _gameRecord() => GameRecord(
    seed: _seed,
    players: [for (final s in seats) s.name],
    winner: _state.lastHand!.winner,
    finalScores: _state.finalScores ?? _state.scores,
    hands: _state.handNo,
    handResults: _handResults,
  );

  /// A wait that [dispose] cuts short, so no timer outlives the controller.
  Future<void> _wait(Duration d) {
    final done = Completer<void>();
    _waitTimer = Timer(d, done.complete);
    _waitDone = done;
    return done.future;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _thinkingTimer?.cancel();
    _waitTimer?.cancel();
    final waiting = _waitDone;
    if (waiting != null && !waiting.isCompleted) waiting.complete();
    final ask = _humanAsk;
    if (ask != null) {
      _humanAsk = null;
      _humanLegal = const [];
      for (final s in seats) {
        if (s.player is HumanPlayer) (s.player as HumanPlayer).cancel(ask);
      }
    }
    super.dispose();
  }
}
