import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/hand_arrangement.dart';
import 'package:gin_app/src/models/move_chances.dart';
import 'package:gin_app/src/ui/arranged_hand.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'support/phone_view.dart';

Card _c(String text) => Card.parse(text);

/// Hand A from the plan with K♦: groups `4♣ 4♥ 4♠`, `7♦ 8♦ 9♦ 10♦`,
/// `A♠ 2♥ 3♥ K♦`.
final _handA = Card.parseAll('A♠ 2♥ 3♥ 4♣ 4♥ 4♠ 7♦ 8♦ 9♦ 10♦ K♦');

const _pile = Rect.fromLTWH(200, 200, 72, 102);

/// What the hand reported.
class _Log {
  final taps = <Card>[];
  final discards = <Card>[];
}

/// Shows [arrangement] in an [ArrangedHand] at the bottom of a 390×844
/// screen; moves are applied to it. Returns a setter for a new arrangement.
Future<void Function(HandArrangement)> _show(
  WidgetTester tester,
  HandArrangement arrangement,
  _Log log, {
  bool disableAnimations = false,
  Rect? drawnFrom,
  Map<Card, double>? guesses,
  Map<Card, MoveChance>? moveChances,
  Card? selected,
}) async {
  setPhoneView(tester);
  late void Function(HandArrangement) set;
  await pumpThemed(
    tester,
    MediaQuery(
      data: MediaQueryData(
        size: const Size(390, 844),
        disableAnimations: disableAnimations,
      ),
      child: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) {
            set = (a) => setState(() => arrangement = a);
            return Column(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: ArrangedHand(
                    arrangement: arrangement,
                    selected: selected,
                    guesses: guesses,
                    moveChances: moveChances,
                    cardWidth: 72,
                    drawnFrom: drawnFrom,
                    discardPile: _pile,
                    onTap: log.taps.add,
                    onMove: (card, {required beside, required after}) =>
                        setState(
                          () => arrangement = arrangement.move(
                            card,
                            beside: beside,
                            after: after,
                          ),
                        ),
                    onDropOnDiscard: log.discards.add,
                  ),
                ),
                const SizedBox(height: 80),
              ],
            );
          },
        ),
      ),
    ),
  );
  await tester.pump();
  return (a) {
    set(a);
  };
}

/// The rectangle of each widget [finder] finds.
List<Rect> _rects(WidgetTester tester, Finder finder) => [
  for (final e in finder.evaluate())
    tester.getRect(find.byElementPredicate((x) => x == e)),
];

Rect _rect(WidgetTester tester, Card card) =>
    tester.getRect(find.bySemanticsLabel(card.toString()));

/// Drags [card] by its visible left edge so that its centre lands on [to].
Future<void> _dragTo(WidgetTester tester, Card card, Offset to) async {
  final r = _rect(tester, card);
  final grab = r.topLeft + const Offset(8, 60);
  await tester.dragFrom(grab, to - r.center);
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('groups are labelled Set, Run and Loose', (tester) async {
    await _show(tester, HandArrangement.sorted(_handA), _Log());
    expect(find.text('Set'), findsOneWidget);
    expect(find.text('Run'), findsOneWidget);
    expect(find.text('Loose'), findsOneWidget);
    for (final card in _handA) {
      expect(find.bySemanticsLabel(card.toString()), findsOneWidget);
    }
  });

  testWidgets('the drawn card is last, marked New, the rest stays', (
    tester,
  ) async {
    final before = HandArrangement.sorted(_handA.take(10));
    final set = await _show(tester, before, _Log());
    final after = before.withHand([...before.cards, _c('K♦')]);
    set(after);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    final k = _rect(tester, _c('K♦'));
    for (final card in before.cards) {
      final r = _rect(tester, card);
      expect(r.top, lessThanOrEqualTo(k.top));
      if ((r.top - k.top).abs() < 1) expect(r.left, lessThan(k.left));
    }
    expect(after.groups.take(before.groups.length), before.groups);
    expect(find.text('New'), findsOneWidget);
    expect(tester.getSemantics(find.bySemanticsLabel('K♦')).value, 'New');
    expect(
      find.byKey(const ValueKey('arranged-hand-new-ring')),
      findsOneWidget,
    );
  });

  testWidgets('a tap reports the card', (tester) async {
    final log = _Log();
    await _show(tester, HandArrangement.sorted(_handA), log);
    await tester.tapAt(_rect(tester, _c('4♥')).topLeft + const Offset(6, 60));
    expect(log.taps, [_c('4♥')]);
  });

  testWidgets('a drop on the right half of a card puts it after it', (
    tester,
  ) async {
    final log = _Log();
    await _show(tester, HandArrangement.sorted(_handA), log);
    await _dragTo(
      tester,
      _c('K♦'),
      _rect(tester, _c('4♥')).center + const Offset(12, 0),
    );
    final a = _rect(tester, _c('4♥'));
    final k = _rect(tester, _c('K♦'));
    final s = _rect(tester, _c('4♠'));
    expect(k.top, a.top);
    expect(k.left, greaterThan(a.left));
    expect(s.left, greaterThan(k.left));
    expect(log.taps, isEmpty);
  });

  testWidgets('a drop on the left half of a card puts it before it', (
    tester,
  ) async {
    await _show(tester, HandArrangement.sorted(_handA), _Log());
    await _dragTo(
      tester,
      _c('K♦'),
      _rect(tester, _c('4♥')).center - const Offset(12, 0),
    );
    final c = _rect(tester, _c('4♣'));
    final k = _rect(tester, _c('K♦'));
    final h = _rect(tester, _c('4♥'));
    expect(k.top, h.top);
    expect(k.left, greaterThan(c.left));
    expect(h.left, greaterThan(k.left));
  });

  testWidgets('a drop far above the hand puts the card back', (tester) async {
    final log = _Log();
    await _show(tester, HandArrangement.sorted(_handA), log);
    final before = _rect(tester, _c('K♦'));
    await _dragTo(tester, _c('K♦'), const Offset(60, 120));
    expect(_rect(tester, _c('K♦')), before);
    expect(log.discards, isEmpty);
  });

  testWidgets('a drop on the discard pile reports it and puts the card back', (
    tester,
  ) async {
    final log = _Log();
    await _show(tester, HandArrangement.sorted(_handA), log);
    final before = _rect(tester, _c('K♦'));
    await _dragTo(tester, _c('K♦'), _pile.center + const Offset(20, -20));
    expect(log.discards, [_c('K♦')]);
    expect(_rect(tester, _c('K♦')), before);
  });

  testWidgets('a drop still moves the card when the hand changed meanwhile', (
    tester,
  ) async {
    final before = HandArrangement.sorted(_handA.take(10));
    final set = await _show(tester, before, _Log());
    final r = _rect(tester, _c('A♠'));
    final target = _rect(tester, _c('4♥')).center + const Offset(12, 0);
    final gesture = await tester.startGesture(r.topLeft + const Offset(8, 60));
    await gesture.moveBy(const Offset(0, -20));
    await tester.pump();
    set(before.withHand([...before.cards, _c('K♦')]));
    await tester.pump();
    await gesture.moveTo(r.topLeft + const Offset(8, 60) + (target - r.center));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final h = _rect(tester, _c('4♥'));
    final a = _rect(tester, _c('A♠'));
    expect(a.top, h.top);
    expect(a.left, greaterThan(h.left));
    expect(_rect(tester, _c('4♠')).left, greaterThan(a.left));
    expect(find.bySemanticsLabel('K♦'), findsOneWidget);
  });

  testWidgets(
    'a card that leaves the hand mid-drag is back in its slot later',
    (tester) async {
      final full = HandArrangement.sorted(_handA);
      final set = await _show(tester, full, _Log());
      final slot = _rect(tester, _c('K♦'));
      final gesture = await tester.startGesture(
        slot.topLeft + const Offset(8, 60),
      );
      await gesture.moveBy(const Offset(0, -20));
      await tester.pump();
      await gesture.moveBy(const Offset(-40, -80));
      await tester.pump();
      set(HandArrangement.sorted(_handA.where((c) => c != _c('K♦'))));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      set(full);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(_rect(tester, _c('K♦')), slot);
    },
  );

  testWidgets('a drawn card starts at the pile it came from', (tester) async {
    const stock = Rect.fromLTWH(90, 200, 72, 102);
    final before = HandArrangement.sorted(_handA.take(10));
    final set = await _show(tester, before, _Log(), drawnFrom: stock);
    set(before.withHand([...before.cards, _c('K♦')]));
    await tester.pump();
    final start = _rect(tester, _c('K♦'));
    expect((start.left - stock.left).abs(), lessThan(1));
    expect(start.top, lessThan(stock.bottom));
    await tester.pumpAndSettle();
    expect(_rect(tester, _c('K♦')).top, greaterThan(stock.bottom));
  });

  testWidgets('with animations disabled a drawn card is in place at once', (
    tester,
  ) async {
    const stock = Rect.fromLTWH(90, 200, 72, 102);
    final before = HandArrangement.sorted(_handA.take(10));
    final set = await _show(
      tester,
      before,
      _Log(),
      drawnFrom: stock,
      disableAnimations: true,
    );
    set(before.withHand([...before.cards, _c('K♦')]));
    await tester.pump();
    final now = _rect(tester, _c('K♦'));
    await tester.pump(const Duration(seconds: 1));
    expect(_rect(tester, _c('K♦')), now);
    expect(now.top, greaterThan(stock.bottom));
  });

  group("the opponent's guess", () {
    /// A different chance for each card of [_handA]: 3%, 12%, 21%, … 93%.
    final guesses = {
      for (final (i, card) in _handA.indexed) card: (3 + 9 * i) / 100,
    };
    String percent(Card card) => '${(guesses[card]! * 100).round()}%';
    final chips = find.byKey(const ValueKey('arranged-hand-guess'));
    Finder chipOf(Card card) => find.descendant(
      of: find.bySemanticsLabel(card.toString()),
      matching: chips,
    );

    testWidgets('one chip per card shows the whole percent', (tester) async {
      await _show(
        tester,
        HandArrangement.sorted(_handA),
        _Log(),
        guesses: guesses,
      );
      expect(chips, findsNWidgets(_handA.length));
      for (final card in _handA) {
        expect(
          find.descendant(of: chipOf(card), matching: find.text(percent(card))),
          findsOneWidget,
          reason: '$card',
        );
      }
      final text = tester.widget<Text>(
        find.descendant(of: chipOf(_c('K♦')), matching: find.byType(Text)),
      );
      expect(text.style!.fontSize, greaterThanOrEqualTo(12));
      expect(text.style!.color, AppColors.teal);
    });

    testWidgets('no chips without guesses', (tester) async {
      await _show(tester, HandArrangement.sorted(_handA), _Log());
      expect(chips, findsNothing);
      expect(find.textContaining('%'), findsNothing);
    });

    testWidgets('the semantics value says the guess', (tester) async {
      final before = HandArrangement.sorted(_handA.take(10));
      final set = await _show(tester, before, _Log(), guesses: guesses);
      expect(
        tester.getSemantics(find.bySemanticsLabel('4♥')).value,
        'opponent guesses ${percent(_c('4♥'))}',
      );
      set(before.withHand([...before.cards, _c('K♦')]));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        tester.getSemantics(find.bySemanticsLabel('K♦')).value,
        'New, opponent guesses ${percent(_c('K♦'))}',
      );
    });

    testWidgets('a chip sits on the lower edge, clear of the rank and of the '
        'next card', (tester) async {
      await _show(
        tester,
        HandArrangement.sorted(_handA),
        _Log(),
        guesses: guesses,
      );
      final layout = [
        for (final card in _handA) (card: card, rect: _rect(tester, card)),
      ]..sort((a, b) => a.rect.left.compareTo(b.rect.left));
      for (final (:card, rect: _) in layout) {
        final chip = tester.getRect(chipOf(card));
        final face = tester.getRect(
          find.descendant(
            of: find.bySemanticsLabel(card.toString()),
            matching: find.byKey(const ValueKey('playing-card-body')),
          ),
        );
        final cardBottom = face.bottom;
        expect(chip.top, lessThan(cardBottom), reason: '$card');
        expect(chip.bottom, greaterThan(cardBottom), reason: '$card');
        final rank = tester.getRect(
          find.descendant(
            of: find.bySemanticsLabel(card.toString()),
            matching: find.byKey(const ValueKey('playing-card-rank')),
          ),
        );
        final suit = tester.getRect(
          find.descendant(
            of: find.bySemanticsLabel(card.toString()),
            matching: find.byKey(const ValueKey('playing-card-big-suit')),
          ),
        );
        expect(chip.overlaps(rank), isFalse, reason: '$card');
        expect(chip.overlaps(suit), isFalse, reason: '$card');
        // No card drawn over this one covers the chip.
        for (final other in layout) {
          if (other.card == card) continue;
          final otherFace = tester.getRect(
            find.descendant(
              of: find.bySemanticsLabel(other.card.toString()),
              matching: find.byKey(const ValueKey('playing-card-body')),
            ),
          );
          if (otherFace.left > face.left && otherFace.overlaps(face)) {
            expect(chip.overlaps(otherFace), isFalse, reason: '$card');
          }
        }
        // Not over the group labels.
        for (final label in ['Set', 'Run', 'Loose']) {
          expect(
            chip.overlaps(tester.getRect(find.text(label))),
            isFalse,
            reason: '$card and $label',
          );
        }
      }
    });

    testWidgets('a chip rises with the selected card', (tester) async {
      await _show(
        tester,
        HandArrangement.sorted(_handA),
        _Log(),
        guesses: guesses,
      );
      final down = tester.getRect(chipOf(_c('4♥')));
      await _show(
        tester,
        HandArrangement.sorted(_handA),
        _Log(),
        guesses: guesses,
        selected: _c('4♥'),
      );
      await tester.pumpAndSettle();
      final up = tester.getRect(chipOf(_c('4♥')));
      expect(up.left, down.left);
      expect(up.top, lessThan(down.top));
    });

    for (final lifted in [false, true]) {
      testWidgets('on a new card the chip is painted above the ring'
          '${lifted ? ', also when the card is selected' : ''}', (
        tester,
      ) async {
        final before = HandArrangement.sorted(_handA.take(10));
        final k = _c('K♦');
        final set = await _show(
          tester,
          before,
          _Log(),
          guesses: guesses,
          selected: lifted ? k : null,
        );
        set(before.withHand([...before.cards, k]));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));

        final ring = find.byKey(const ValueKey('arranged-hand-new-ring'));
        // They do share a place, so the order of painting counts.
        expect(
          tester.getRect(chipOf(k)).overlaps(tester.getRect(ring)),
          isTrue,
        );
        // Neither is an ancestor of the other: the later one is painted above.
        final painted = find
            .descendant(
              of: find.bySemanticsLabel(k.toString()),
              matching: find.byWidgetPredicate(
                (w) =>
                    w.key == const ValueKey('arranged-hand-new-ring') ||
                    w.key == const ValueKey('arranged-hand-guess'),
              ),
            )
            .evaluate()
            .map((e) => e.widget.key);
        expect(painted, const [
          ValueKey('arranged-hand-new-ring'),
          ValueKey('arranged-hand-guess'),
        ]);
      });
    }

    testWidgets('a chip moves with the dragged card', (tester) async {
      await _show(
        tester,
        HandArrangement.sorted(_handA),
        _Log(),
        guesses: guesses,
      );
      final card = _rect(tester, _c('K♦'));
      final chip = tester.getRect(chipOf(_c('K♦')));
      final gesture = await tester.startGesture(
        card.topLeft + const Offset(8, 60),
      );
      await gesture.moveBy(const Offset(-30, -100));
      await tester.pump();
      final moved = _rect(tester, _c('K♦'));
      expect(
        tester.getRect(chipOf(_c('K♦'))).topLeft - chip.topLeft,
        moved.topLeft - card.topLeft,
      );
      await gesture.up();
      await tester.pumpAndSettle();
    });
  });

  group("the Level 1 bot's chances", () {
    /// A different chance for each card of [_handA], 0 up to 1; the Level 1
    /// bot would discard 4♥.
    final moveChances = {
      for (final (i, card) in _handA.indexed)
        card: MoveChance(i / 10, best: card == _c('4♥')),
    };
    final chips = find.byKey(const ValueKey('arranged-hand-move-chance'));
    Finder chipOf(Card card) => find.descendant(
      of: find.bySemanticsLabel(card.toString()),
      matching: chips,
    );
    Finder partOf(Card card, String key) => find.descendant(
      of: find.bySemanticsLabel(card.toString()),
      matching: find.byKey(ValueKey(key)),
    );

    testWidgets('one chip per card shows its chance', (tester) async {
      await _show(
        tester,
        HandArrangement.sorted(_handA),
        _Log(),
        moveChances: moveChances,
      );
      expect(chips, findsNWidgets(_handA.length));
      for (final card in _handA) {
        expect(
          find.descendant(
            of: chipOf(card),
            matching: find.text(moveChances[card]!.text),
          ),
          findsOneWidget,
          reason: '$card',
        );
      }
    });

    testWidgets("a chip is teal on the surface; the Level 1 bot's move "
        'filled', (tester) async {
      await _show(
        tester,
        HandArrangement.sorted(_handA),
        _Log(),
        moveChances: moveChances,
      );
      (Color?, Color?, double?) look(Card card) {
        final box = tester.widget<Container>(chipOf(card));
        final text = tester.widget<Text>(
          find.descendant(of: chipOf(card), matching: find.byType(Text)),
        );
        return (
          (box.decoration! as BoxDecoration).color,
          text.style!.color,
          text.style!.fontSize,
        );
      }

      final (plainBack, plainText, size) = look(_c('K♦'));
      expect((plainBack, plainText), (AppColors.surface, AppColors.teal));
      expect(size, greaterThanOrEqualTo(12));
      final (bestBack, bestText, _) = look(_c('4♥'));
      expect((bestBack, bestText), (AppColors.teal, AppColors.surface));
    });

    testWidgets('no chips without chances', (tester) async {
      await _show(tester, HandArrangement.sorted(_handA), _Log());
      expect(chips, findsNothing);
    });

    testWidgets('the semantics value says the Level 1 bot', (tester) async {
      final before = HandArrangement.sorted(_handA.take(10));
      final set = await _show(
        tester,
        before,
        _Log(),
        guesses: {_c('4♥'): 0.37},
        moveChances: moveChances,
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('4♥')).value,
        "opponent guesses 37%, Level 1 bot 40%, Level 1 bot's move",
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('A♠')).value,
        'Level 1 bot <1%',
      );
      set(before.withHand([...before.cards, _c('K♦')]));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        tester.getSemantics(find.bySemanticsLabel('K♦')).value,
        'New, Level 1 bot >99%',
      );
    });

    testWidgets('a chip sits on the upper edge, centred on what shows of the '
        'card or above the New tag, clear of the rank, the guess and the '
        'group labels', (tester) async {
      final before = HandArrangement.sorted(_handA.take(10));
      final set = await _show(
        tester,
        before,
        _Log(),
        guesses: {for (final card in _handA) card: 0.5},
        moveChances: moveChances,
      );
      set(before.withHand([...before.cards, _c('K♦')]));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final faces = {
        for (final card in _handA)
          card: tester.getRect(partOf(card, 'playing-card-body')),
      };
      final newTag = tester.getRect(
        find.descendant(
          of: find.bySemanticsLabel('K♦'),
          matching: find.text('New'),
        ),
      );
      for (final card in _handA) {
        final chip = tester.getRect(chipOf(card));
        final face = faces[card]!;
        expect(chip.top, lessThan(face.top), reason: '$card');
        if (card != _c('K♦')) {
          expect(chip.bottom, greaterThan(face.top), reason: '$card');
        }
        for (final part in ['playing-card-rank', 'playing-card-big-suit']) {
          expect(
            chip.overlaps(tester.getRect(partOf(card, part))),
            isFalse,
            reason: '$card $part',
          );
        }
        expect(
          chip.overlaps(tester.getRect(partOf(card, 'arranged-hand-guess'))),
          isFalse,
          reason: '$card guess',
        );
        expect(chip.overlaps(newTag), isFalse, reason: '$card');
        // Centred on the part of the card the next one leaves visible.
        final next = faces.values
            .where((f) => f.left > face.left && f.overlaps(face))
            .map((f) => f.left)
            .fold(face.right, (a, b) => a < b ? a : b);
        expect(
          chip.center.dx,
          moreOrLessEquals((face.left + next) / 2, epsilon: 0.5),
          reason: '$card',
        );
        if (card == _c('K♦')) {
          // The new card's chip: just above its New tag.
          expect(chip.bottom, lessThanOrEqualTo(newTag.top), reason: '$card');
          expect(chip.bottom, greaterThan(newTag.top - 3), reason: '$card');
          continue;
        }
        for (final label in ['Set', 'Run', 'Loose']) {
          for (final at in _rects(tester, find.text(label))) {
            expect(chip.overlaps(at), isFalse, reason: '$card and $label');
          }
        }
      }
    });

    testWidgets("the new card's chip shows when a card lies right of it", (
      tester,
    ) async {
      final before = HandArrangement.sorted(_handA.take(10));
      final set = await _show(
        tester,
        before,
        _Log(),
        moveChances: {...moveChances, _c('2♣'): const MoveChance(0.15)},
      );
      for (final (card, way) in [
        // Sorted: the deadwood A♠ 2♣ 2♥ 3♥.
        (_c('2♣'), (HandArrangement a) => a.sortNext()),
        // Dragged before A♠.
        (
          _c('K♦'),
          (HandArrangement a) =>
              a.move(_c('K♦'), beside: _c('A♠'), after: false),
        ),
      ]) {
        set(before);
        await tester.pump(const Duration(seconds: 1));
        final after = way(before.withHand([...before.cards, card]));
        set(after);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(after.fresh, card);
        final face = tester.getRect(partOf(card, 'playing-card-body'));
        final chip = tester.getRect(chipOf(card));
        final newTag = tester.getRect(
          find.descendant(
            of: find.bySemanticsLabel(card.toString()),
            matching: find.text('New'),
          ),
        );
        final rightOf = [
          for (final other in after.cards)
            if (other != card)
              tester.getRect(partOf(other, 'playing-card-body')),
        ].where((f) => f.left > face.left && f.overlaps(face)).toList();
        expect(rightOf, isNotEmpty, reason: '$card');
        for (final f in rightOf) {
          expect(chip.overlaps(f), isFalse, reason: '$card');
        }
        expect(chip.overlaps(newTag), isFalse, reason: '$card');
      }
    });

    testWidgets('a chip rises with the selected card', (tester) async {
      await _show(
        tester,
        HandArrangement.sorted(_handA),
        _Log(),
        moveChances: moveChances,
      );
      final down = tester.getRect(chipOf(_c('4♥')));
      await _show(
        tester,
        HandArrangement.sorted(_handA),
        _Log(),
        moveChances: moveChances,
        selected: _c('4♥'),
      );
      await tester.pumpAndSettle();
      final up = tester.getRect(chipOf(_c('4♥')));
      expect(up.left, down.left);
      expect(up.top, lessThan(down.top));
    });

    testWidgets('a chip moves with the dragged card', (tester) async {
      await _show(
        tester,
        HandArrangement.sorted(_handA),
        _Log(),
        moveChances: moveChances,
      );
      final card = _rect(tester, _c('K♦'));
      final chip = tester.getRect(chipOf(_c('K♦')));
      final gesture = await tester.startGesture(
        card.topLeft + const Offset(8, 60),
      );
      await gesture.moveBy(const Offset(-30, -100));
      await tester.pump();
      final moved = _rect(tester, _c('K♦'));
      expect(
        tester.getRect(chipOf(_c('K♦'))).topLeft - chip.topLeft,
        moved.topLeft - card.topLeft,
      );
      await gesture.up();
      await tester.pumpAndSettle();
    });
  });
}
