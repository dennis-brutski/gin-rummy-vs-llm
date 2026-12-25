import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/gin_engine.dart' as engine show nextHand;

import '../models/participant.dart';
import 'game_store.dart';
import 'human_player.dart';
import 'pacing.dart';

/// Who plays a seat.
class SeatInfo {
  const SeatInfo({required this.participant, required this.player});

  /// Who it is, for saved games, the log and screens.
  final Participant participant;

  /// What decides its moves.
  final Player player;
}

/// Runs one game: asks each seat's [Player] in turn, applies its action,
/// saves after every action and tells listeners what changed.
class GameController extends ChangeNotifier {
  /// [replay] are the actions of a saved game to continue, [reasons] what is
  /// known of why they were made, as [replaySteps] takes them. [pacing] is how
  /// it waits between bot moves and counts a bot's thinking time.
  GameController({
    required List<SeatInfo> seats,
    required int seed,
    required GameStore store,
    List<String> replay = const [],
    Map<(int, int), String?> reasons = const {},
    this._onDecision,
    this._onGameEnd,
    this._pacing = const TimedPacing(),
  }) : seats = List.unmodifiable(seats),
       _seed = seed,
       _store = store {
    final restored = replaySteps(seed, replay, reasons: reasons);
    if (restored == null) {
      restoreFailed = true;
      unawaited(store.clear());
    }
    _steps = restored ?? [ReplayStep(state: newGame(seed))];
    _restored = _steps.length;
  }

  final List<SeatInfo> seats;
  final int _seed;
  final GameStore _store;
  final Pacing _pacing;
  final void Function(
    GameState before,
    int seat,
    List<Action> legal,
    Decision d,
  )?
  _onDecision;

  /// Called once, when the game is over.
  final void Function(GameRecord record)? _onGameEnd;

  late final List<ReplayStep> _steps;

  /// How many of [_steps] were there when this controller started.
  late final int _restored;

  /// True when the saved game handed in as `replay` no longer replays and a
  /// fresh game was started instead.
  bool restoreFailed = false;

  int? _thinkingSeat;
  Duration _thinkingFor = Duration.zero;
  void Function()? _stopThinking;
  void Function()? _cancelWait;
  Completer<void>? _waitDone;
  List<Action> _humanLegal = const [];
  Future<Decision>? _humanAsk;
  bool _paused = false;
  double _speed = 1;
  bool _running = false;
  bool _lastWasBot = false;

  /// The latest save, under way or done.
  Future<void>? _saving;

  /// Set by [stop] and [dispose]: the game goes no further.
  bool _stopped = false;
  bool _disposed = false;

  /// Every deal and move of the game, in order, also those of a restored game;
  /// a read-only view.
  late final List<ReplayStep> steps = UnmodifiableListView(_steps);

  GameState get state => _state;
  GameState get _state => _steps.last.state;
  int? get thinkingSeat => _thinkingSeat;
  Duration get thinkingFor => _thinkingFor;

  /// The actions the human may tap now; empty unless they are to move.
  List<Action> get humanLegal => _humanLegal;

  /// Each seat's latest decision among [decisions].
  Map<int, Decision> get lastDecision =>
      Map.unmodifiable({for (final d in decisions) d.seat: d.decision});

  /// Every decision since this controller started, with its seat, in order
  /// (a restored game's earlier moves are not among them).
  List<({int seat, Decision decision})> get decisions => List.unmodifiable([
    for (final ReplayStep(:seat, :decision) in _steps.skip(_restored))
      if (seat != null && decision != null) (seat: seat, decision: decision),
  ]);

  /// The result of the hand just finished; null while a hand is in play.
  HandResult? get lastHandResult => _handOver ? _state.lastHand : null;
  bool get paused => _paused;
  double get speed => _speed;

  bool get _handOver => _isOver(_state);

  static bool _isOver(GameState s) =>
      s.phase == Phase.handOver || s.phase == Phase.gameOver;

  /// Whether [seat]'s moves come from [act].
  bool _isHuman(int seat) => seats[seat].player is HumanPlayer;

  /// The seat of the person holding the phone; null in a match between two
  /// non-human players.
  late final int? humanSeat = () {
    final i = seats.indexWhere((s) => s.participant.isHuman);
    return i < 0 ? null : i;
  }();

  /// Plays until the hand is over, the game is paused or the human is asked.
  Future<void> start() async {
    if (_running || _stopped) return;
    _running = true;
    try {
      while (!_stopped && !_paused && !_handOver) {
        if (_isHuman(_state.turn)) {
          _askHuman();
          return;
        }
        if (_lastWasBot) {
          await _wait(Duration(milliseconds: (600 / _speed).round()));
          if (_stopped || _paused) return;
        }
        await _botTurn();
      }
    } finally {
      _running = false;
    }
  }

  /// The human's move; ignored unless the human is to move ([humanLegal] is
  /// not empty) and [a] is legal ([isLegal]), as a [Knock] with chosen melds
  /// may be.
  void act(Action a) {
    if (_stopped || _humanLegal.isEmpty || !isLegal(_state, a)) return;
    _humanLegal = const [];
    (seats[_state.turn].player as HumanPlayer).submit(a);
  }

  /// Deals the next hand after a hand over and plays on.
  Future<void> nextHand() async {
    if (_state.phase != Phase.handOver || _stopped) return;
    _steps.add(ReplayStep(state: engine.nextHand(_state)));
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
    if (!_paused || _running || _stopped || _handOver) return;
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
      if (_stopped) return;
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
    _stopThinking = _pacing.every(const Duration(milliseconds: 100), () {
      _thinkingFor += const Duration(milliseconds: 100);
      _notify();
    });
    _notify();
    final Decision d;
    try {
      d = await seats[seat].player.decide(viewFor(before, seat), legal);
    } finally {
      _stopThinking?.call();
      _stopThinking = null;
      _thinkingSeat = null;
    }
    if (_stopped) return;
    await _record(before, seat, legal, d);
    _lastWasBot = true;
  }

  Future<void> _record(
    GameState before,
    int seat,
    List<Action> legal,
    Decision d,
  ) async {
    if (!isLegal(before, d.action)) {
      throw StateError(
        '${seats[seat].participant.logName} (seat $seat) '
        'played illegal "${d.action.id}"',
      );
    }
    _steps.add(
      ReplayStep(
        state: apply(before, d.action),
        before: before,
        action: d.action,
        decision: d,
      ),
    );
    _onDecision?.call(before, seat, legal, d);
    if (_state.phase == Phase.gameOver) _onGameEnd?.call(_gameRecord());
    // Before listeners hear of the move, so [stop] always knows its save.
    final saving = _saving = _save();
    _notify();
    await saving;
  }

  /// Saves the game as it is now; a finished one is kept for Results and no
  /// longer offered to continue.
  Future<void> _save() async {
    final saved = SavedGame(
      seed: _seed,
      players: [for (final s in seats) s.participant.id],
      actions: [for (final step in _steps) ?step.action?.id],
    );
    if (_state.phase == Phase.gameOver) {
      await _store.addFinished(saved);
      await _store.clear();
    } else {
      await _store.save(saved);
    }
  }

  GameRecord _gameRecord() => GameRecord(
    seed: _seed,
    players: [for (final s in seats) s.participant.logName],
    winner: _state.lastHand!.winner,
    finalScores: _state.finalScores ?? _state.scores,
    hands: _state.handNo,
    handResults: [
      for (final ReplayStep(:state) in _steps)
        if (_isOver(state)) state.lastHand!,
    ],
  );

  /// A wait that [stop] and [dispose] cut short, so no timer outlives the controller.
  Future<void> _wait(Duration d) {
    final done = Completer<void>();
    _waitDone = done;
    _cancelWait = _pacing.after(d, () {
      _cancelWait = null;
      if (!done.isCompleted) done.complete();
    });
    return done.future;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Ends play for good: no move is made or recorded any more, a bot's late
  /// answer is dropped and no hand is dealt. Completes when a save already
  /// under way is done, also when it failed; whoever plays the game on
  /// ([start], [step]) gets that error. Listeners stay usable until [dispose],
  /// which may come before or after.
  Future<void> stop() async {
    _halt();
    try {
      await _saving;
    } on Object {
      // Not this caller's: see above.
    }
  }

  /// Lets nothing go on, and ends the timers.
  void _halt() {
    _stopped = true;
    _stopThinking?.call();
    _stopThinking = null;
    _cancelWait?.call();
    _cancelWait = null;
    final waiting = _waitDone;
    if (waiting != null && !waiting.isCompleted) waiting.complete();
  }

  @override
  void dispose() {
    _disposed = true;
    _halt();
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
