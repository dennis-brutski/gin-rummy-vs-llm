import 'dart:math' as math;

import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import '../game/action_text.dart';
import '../game/game_controller.dart';
import '../game/game_steps.dart';
import '../game/game_store.dart';
import '../game/hand_reviewer.dart';
import 'hand_parts.dart';
import 'phone_layout.dart';
import 'playing_card.dart';
import 'review_panel.dart';
import 'theme.dart';

/// After a hand: who scored and how, both hands with melds and lay-offs, the
/// review of the hand, the cards left in the stock, how each model played (when
/// it gives reasons), the running score, and `Next hand` or, at game over, the
/// winner, `Review of the game` and `Home`. On a phone held sideways, the hands are side by side.
class HandResultScreen extends StatelessWidget {
  const HandResultScreen({
    super.key,
    required this.controller,
    this.reviewer,
    this.onShow,
    this.onReviewGame,
    required this.onNext,
    required this.onHome,
  });

  final GameController controller;

  /// Has the review of the hand, or makes it; null shows none.
  final HandReviewer? reviewer;

  /// Shows a costly move: opens the replay of [game], the game so far, at the
  /// step just before it.
  final void Function(SavedGame game, int step)? onShow;

  /// Opens the review of the whole [game]; offered after the last hand of a
  /// game with a human. Null offers none.
  final ValueChanged<SavedGame>? onReviewGame;

  final VoidCallback onNext;
  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final s = c.state;
    final r = c.lastHandResult ?? engine.HandResult.drawn;
    final you = c.humanSeat;
    final names = [for (final seat in c.seats) seat.participant.label];
    final headline = _Headline(handNo: s.handNo, result: r, names: names);
    final hands = [
      for (final seat in _handOrder(r, you))
        _HandPanel(
          name: names[seat],
          role: _role(r, seat),
          isAi: _isTeal(seat, you),
          arrangement: _arrangement(r, seat, s.hands[seat]),
          laidOff: seat == r.knocker ? const [] : r.laidOff,
          note: _note(r, seat, names),
        ),
    ];
    final below = [
      if (reviewer case final reviewer? when you != null)
        _Review(
          reviewer: reviewer,
          game: c.saved,
          hand: currentHand(c.steps),
          lost: r.winner == 1 - you,
          onShow: onShow,
        ),
      if (s.stock.isNotEmpty) StockLeft(stock: s.stock),
      for (final seat in [0, 1])
        if (seat != you && c.seats[seat].participant.givesReasons)
          _AiMoves(name: names[seat], moves: _aiMoves(c, seat)),
    ];
    final score = _ScoreLine(names: names, scores: s.scores, you: you);
    final gameOver = s.phase == engine.Phase.gameOver
        ? _gameOverText(s, names, you)
        : null;
    final review = switch (onReviewGame) {
      final open? when gameOver != null && you != null => _ReviewButton(
        onPressed: () => open(c.saved),
      ),
      _ => null,
    };
    if (isLandscapePhone(context)) {
      return _Landscape(
        headline: headline,
        hands: hands,
        below: below,
        score: score,
        gameOver: gameOver,
        review: review,
        button: gameOver == null
            ? _BigButton(text: 'Next hand', onPressed: onNext)
            : _BigButton(text: 'Home', onPressed: onHome),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      headline,
                      for (final hand in hands) ...[
                        const SizedBox(height: 14),
                        hand,
                      ],
                      ..._spaced(below),
                      const SizedBox(height: 14),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              score,
              const SizedBox(height: 10),
              if (gameOver != null)
                _GameOver(text: gameOver, review: review, onHome: onHome)
              else
                _BigButton(text: 'Next hand', onPressed: onNext),
            ],
          ),
        ),
      ),
    );
  }

  /// [parts] with a gap above each; [_Review] has its own, as it may be empty.
  static List<Widget> _spaced(List<Widget> parts) => [
    for (final part in parts) ...[
      if (part is! _Review) const SizedBox(height: 14),
      part,
    ],
  ];

  /// Teal for the AI against a human; in a match, seat 1 is amber and seat
  /// 2 teal, as on the spectator screen.
  static bool _isTeal(int seat, int? you) =>
      you == null ? seat == 1 : seat != you;

  /// The knocker first, as in the mockup; on a draw, the AI (or, in a match,
  /// seat 1) first.
  static List<int> _handOrder(engine.HandResult r, int? you) {
    final first = r.knocker ?? (you == null ? 0 : 1 - you);
    return [first, 1 - first];
  }

  static String? _role(engine.HandResult r, int seat) {
    if (seat != r.knocker) return null;
    return switch (r.kind) {
      engine.EndKind.knock => 'knocked',
      engine.EndKind.gin => 'gin',
      engine.EndKind.bigGin => 'big gin',
      engine.EndKind.draw => null,
    };
  }

  static engine.MeldResult _arrangement(
    engine.HandResult r,
    int seat,
    List<engine.Card> hand,
  ) {
    if (r.kind == engine.EndKind.draw) return engine.bestMelds(hand);
    return seat == r.knocker ? r.knockerMelds! : r.defenderMelds!;
  }

  static String _note(engine.HandResult r, int seat, List<String> names) {
    if (r.kind == engine.EndKind.draw) return '';
    final parts = <String>[];
    if (seat == r.knocker && r.laidOff.isNotEmpty) {
      parts.add(
        '${names[1 - seat]} laid off ${r.laidOff.join(' ')} on these melds.',
      );
    }
    if (seat == r.winner) {
      final rest = r.points - r.bonus;
      parts.add(switch (r.kind) {
        engine.EndKind.gin => 'Gin: ${r.bonus} bonus + $rest deadwood.',
        engine.EndKind.bigGin => 'Big gin: ${r.bonus} bonus + $rest deadwood.',
        _ when r.undercut => 'Undercut: ${r.bonus} bonus + $rest difference.',
        _ => 'Knock: $rest difference.',
      });
    }
    return parts.join(' ');
  }

  /// [ai]'s known decisions this hand, with their move numbers.
  static List<(int, engine.Decision)> _aiMoves(GameController c, int ai) => [
    for (final s in currentHand(c.steps).movesOf(ai))
      if (s.decision case final d?) (s.before!.history.length + 1, d),
  ];

  static String _gameOverText(
    engine.GameState s,
    List<String> names,
    int? you,
  ) {
    final w = s.lastHand?.winner ?? 0;
    final f = s.finalScores ?? s.scores;
    final who = w == you ? '${names[w]} win' : '${names[w]} wins';
    return 'Game over: $who ${f[w]}–${f[1 - w]}';
  }
}

/// The result on a phone held sideways: the two [hands] side by side with the
/// other parts [below] them, which scroll between the [headline] and one line with
/// the [score], the [gameOver] text and the [button], with [review] above it.
class _Landscape extends StatelessWidget {
  const _Landscape({
    required this.headline,
    required this.hands,
    required this.below,
    required this.score,
    required this.gameOver,
    required this.review,
    required this.button,
  });

  final Widget headline;
  final List<Widget> hands;
  final List<Widget> below;
  final Widget score;
  final String? gameOver;
  final Widget? review;
  final Widget button;

  /// Larger text above and below would leave no room for the hands.
  static const double _maxScale = 1.3;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MediaQuery.withClampedTextScaling(
                maxScaleFactor: _maxScale,
                child: headline,
              ),
              const SizedBox(height: 8),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Larger, the deadwood would not fit half the width.
                      MediaQuery.withClampedTextScaling(
                        maxScaleFactor: 2,
                        child: IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: hands.first),
                              const SizedBox(width: 12),
                              Expanded(child: hands.last),
                            ],
                          ),
                        ),
                      ),
                      ...HandResultScreen._spaced(below),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              MediaQuery.withClampedTextScaling(
                maxScaleFactor: _maxScale,
                child: _bottomLine(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bottomLine() {
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          Expanded(
            // Too narrow for both, the end of the game goes below the score.
            child: Wrap(
              spacing: 24,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                score,
                if (gameOver case final text?)
                  Text(
                    text,
                    style: const TextStyle(
                      fontFamily: 'Space Grotesk',
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.text,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          SizedBox(
            width: math.min(300, constraints.maxWidth * 0.36),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (review case final review?) ...[
                  review,
                  const SizedBox(height: 6),
                ],
                button,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// `You` takes the plural verb.
String _verb(String name, String singular, String plural) =>
    name == 'You' ? plural : singular;

class _Headline extends StatelessWidget {
  const _Headline({
    required this.handNo,
    required this.result,
    required this.names,
  });

  final int handNo;
  final engine.HandResult result;
  final List<String> names;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final title = switch (r.kind) {
      engine.EndKind.draw => 'Draw',
      engine.EndKind.gin => 'Gin! +${r.points}',
      engine.EndKind.bigGin => 'Big gin! +${r.points}',
      engine.EndKind.knock when r.undercut => 'Undercut! +${r.points}',
      engine.EndKind.knock => 'Knock +${r.points}',
    };
    final hand = Text(
      'HAND $handNo',
      style: const TextStyle(
        fontSize: 12,
        letterSpacing: 1,
        color: AppColors.muted,
      ),
    );
    final landscape = isLandscapePhone(context);
    final align = landscape ? TextAlign.left : TextAlign.center;
    final headline = Text(
      title,
      textAlign: align,
      style: const TextStyle(
        fontFamily: 'Space Grotesk',
        fontSize: 30,
        fontWeight: FontWeight.w700,
        color: AppColors.amber,
      ),
    );
    final sentence = Text(
      _subtitle(),
      textAlign: align,
      style: const TextStyle(fontSize: 14, color: AppColors.muted),
    );
    if (!landscape) {
      return Column(
        children: [
          hand,
          const SizedBox(height: 4),
          headline,
          const SizedBox(height: 4),
          sentence,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        hand,
        LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: constraints.maxWidth / 2),
                child: headline,
              ),
              const SizedBox(width: 16),
              Expanded(child: sentence),
            ],
          ),
        ),
      ],
    );
  }

  String _subtitle() {
    final r = result;
    if (r.kind == engine.EndKind.draw) {
      return 'The hand is a draw. Nobody scores.';
    }
    final k = names[r.knocker!];
    final d = names[1 - r.knocker!];
    final dDead = r.defenderMelds!.deadwoodPoints;
    final what = switch (r.kind) {
      engine.EndKind.knock =>
        '$k knocked with ${r.knockerMelds!.deadwoodPoints}. '
            '$d had $dDead${r.laidOff.isEmpty ? '' : ' after laying off'}.',
      engine.EndKind.gin => '$k went gin. $d had $dDead.',
      _ => '$k made big gin. $d had $dDead.',
    };
    final w = names[r.winner!];
    return '$what $w ${_verb(w, 'scores', 'score')} ${r.points}.';
  }
}

/// One player's hand: melds, lay-offs (defender) and loose cards.
class _HandPanel extends StatelessWidget {
  const _HandPanel({
    required this.name,
    required this.role,
    required this.isAi,
    required this.arrangement,
    required this.laidOff,
    required this.note,
  });

  final String name;
  final String? role;
  final bool isAi;
  final engine.MeldResult arrangement;
  final List<engine.Card> laidOff;
  final String note;

  @override
  Widget build(BuildContext context) {
    final groups = <Widget>[
      for (final m in arrangement.melds) _Group(cards: m),
      if (laidOff.isNotEmpty) _Group(cards: laidOff, laidOff: true),
      if (arrangement.deadwood.isNotEmpty)
        _Group(cards: arrangement.deadwood, loose: true),
    ];
    final notes = [
      if (laidOff.isNotEmpty) 'Laid off: ${laidOff.join(' ')}.',
      if (note.isNotEmpty) note,
    ];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  role == null ? name : '$name ($role)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text.rich(
                TextSpan(
                  text: 'Deadwood ',
                  children: [
                    TextSpan(
                      text: '${arrangement.deadwoodPoints}',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: isAi ? AppColors.teal : AppColors.amber,
                      ),
                    ),
                  ],
                ),
                style: const TextStyle(fontSize: 14, color: AppColors.muted),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 10, runSpacing: 8, children: groups),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              notes.join(' '),
              style: const TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ],
        ],
      ),
    );
  }
}

/// Overlapping small cards; laid-off cards get a solid amber ring, loose
/// ones their dashed outline.
class _Group extends StatelessWidget {
  const _Group({required this.cards, this.loose = false, this.laidOff = false});

  final List<engine.Card> cards;
  final bool loose;
  final bool laidOff;

  static const double _w = 34;
  static const double _step = 16;

  @override
  Widget build(BuildContext context) {
    final height = cardHeight(_w);
    final row = SizedBox(
      width: _w + _step * (cards.length - 1),
      height: height,
      child: Stack(
        children: [
          for (var i = 0; i < cards.length; i++)
            Positioned(
              left: i * _step,
              top: 0,
              child: PlayingCard(card: cards[i], width: _w, loose: loose),
            ),
        ],
      ),
    );
    if (!laidOff) return row;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.amber),
        color: AppColors.amber.withValues(alpha: 0.15),
      ),
      child: row,
    );
  }
}

/// The review of [hand], the last of [game], with a gap above it; nothing
/// while there is none.
class _Review extends StatelessWidget {
  const _Review({
    required this.reviewer,
    required this.game,
    required this.hand,
    required this.lost,
    required this.onShow,
  });

  final HandReviewer reviewer;
  final SavedGame game;
  final ReplayHand hand;
  final bool lost;
  final void Function(SavedGame game, int step)? onShow;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: reviewer,
      builder: (context, _) {
        final review = reviewer.reviewOf(game.seed, hand.number);
        final progress = reviewer.progressOf(game.seed, hand.number);
        if (review == null && progress == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 14),
          child: ReviewPanel(
            review: review,
            progress: progress,
            lost: lost,
            onShow: (costly) => onShow?.call(game, hand.start + costly.move),
          ),
        );
      },
    );
  }
}

class _AiMoves extends StatelessWidget {
  const _AiMoves({required this.name, required this.moves});

  final String name;
  final List<(int, engine.Decision)> moves;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'How $name played the hand',
          style: const TextStyle(
            fontFamily: 'Space Grotesk',
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        for (final (n, d) in moves)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 56,
                  child: Text(
                    'Move $n',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.muted,
                    ),
                  ),
                ),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: describeAction(d.action),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: AppColors.teal,
                          ),
                        ),
                        if (d.reason != null && d.reason!.isNotEmpty)
                          TextSpan(text: ' “${d.reason}”'),
                      ],
                    ),
                    style: const TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      color: AppColors.text,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _ScoreLine extends StatelessWidget {
  const _ScoreLine({
    required this.names,
    required this.scores,
    required this.you,
  });

  final List<String> names;
  final List<int> scores;

  /// The human's seat, shown first in amber; null in a match (seat 1 first).
  final int? you;

  @override
  Widget build(BuildContext context) {
    // A long model name shrinks; the score always shows.
    Widget seat(int i) => Flexible(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Flexible(
            child: Text(
              '${names[i]} ',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontFamily: 'Space Grotesk', fontSize: 15),
            ),
          ),
          Text(
            '${scores[i]}',
            style: TextStyle(
              fontFamily: 'Space Grotesk',
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: HandResultScreen._isTeal(i, you)
                  ? AppColors.teal
                  : AppColors.amber,
            ),
          ),
        ],
      ),
    );
    return Semantics(
      label: 'Score, ${names[0]} ${scores[0]}, ${names[1]} ${scores[1]}',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: isLandscapePhone(context)
            ? MainAxisSize.min
            : MainAxisSize.max,
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          seat(you ?? 0),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 18),
            child: Text('·', style: TextStyle(color: AppColors.muted)),
          ),
          seat(1 - (you ?? 0)),
        ],
      ),
    );
  }
}

class _GameOver extends StatelessWidget {
  const _GameOver({
    required this.text,
    required this.review,
    required this.onHome,
  });

  final String text;
  final Widget? review;
  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontFamily: 'Space Grotesk',
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: AppColors.text,
          ),
        ),
        const SizedBox(height: 10),
        if (review case final review?) ...[review, const SizedBox(height: 8)],
        _BigButton(text: 'Home', onPressed: onHome),
      ],
    );
  }
}

class _ReviewButton extends StatelessWidget {
  const _ReviewButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(44),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      onPressed: onPressed,
      child: const FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          'Review of the game',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

class _BigButton extends StatelessWidget {
  const _BigButton({required this.text, required this.onPressed});

  final String text;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      onPressed: onPressed,
      child: Text(
        text,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    );
  }
}
