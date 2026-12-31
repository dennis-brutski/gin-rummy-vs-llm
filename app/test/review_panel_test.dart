import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/ui/review_panel.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:material_ui/material_ui.dart' hide Action, Card;

import 'support/fake_review_run.dart';
import 'support/phone_view.dart';

/// Three costly moves, the dearest a missed knock.
final _threeMoves = reviewWith(
  after: 0.28,
  cards: 0.01,
  costly: [
    (17, 'discard 7♦', 'knock, discarding K♦', 0.40, 0.52),
    (5, 'draw stock', 'take discard 2♣', 0.44, 0.50),
    (9, 'discard 8♣', 'discard K♦', 0.45, 0.49),
  ],
);

Future<void> _show(
  WidgetTester tester,
  Widget panel, {
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  await loadAppFonts(tester);
  setPhoneView(tester, size: size);
  await pumpThemed(
    tester,
    Scaffold(body: SingleChildScrollView(child: panel)),
    textScale: textScale,
  );
}

ReviewPanel _panel(
  HandReview? review, {
  double? progress,
  bool lost = false,
  ValueChanged<CostlyMove>? onShow,
}) => ReviewPanel(
  review: review,
  progress: progress,
  lost: lost,
  onShow: onShow ?? (_) {},
);

/// The coloured part of the bar beside [label], from its middle line: negative
/// to the left.
double _bar(WidgetTester tester, String label, Color color) {
  final row = find.ancestor(of: find.text(label), matching: find.byType(Row));
  final middle = tester.getCenter(
    find.descendant(
      of: row.first,
      matching: find.byWidgetPredicate(
        (w) => w is ColoredBox && w.color == AppColors.looseLine,
      ),
    ),
  );
  final bar = tester.getRect(
    find.descendant(
      of: row.first,
      matching: find.byWidgetPredicate(
        (w) => w is ColoredBox && w.color == color,
      ),
    ),
  );
  if (bar.center.dx < middle.dx) {
    expect(bar.right, closeTo(middle.dx, 1.5));
    return -bar.width;
  }
  expect(bar.left, closeTo(middle.dx, 1.5));
  return bar.width;
}

void main() {
  test('a change is even below 3 points, otherwise signed whole percent', () {
    expect(changeText(0), 'even');
    expect(changeText(-0.029), 'even');
    expect(changeText(0.029), 'even');
    expect(changeText(-0.23), '\u221223%');
    expect(changeText(0.0649), '+6%');
    expect(changeText(0.03), '+3%');
  });

  testWidgets('the heading and the chance to win before and after', (
    tester,
  ) async {
    await _show(tester, _panel(_threeMoves));
    expect(find.text('Review'), findsOneWidget);
    expect(find.text('Chance to win 50% → 28%'), findsOneWidget);
  });

  testWidgets('a loss goes to the left of the middle and a gain to the right', (
    tester,
  ) async {
    await _show(
      tester,
      const ReviewBars(cards: 0.06, moves: -0.12, rest: 0.01),
    );
    expect(find.text('+6%'), findsOneWidget);
    expect(find.text('−12%'), findsOneWidget);
    final cards = _bar(tester, 'The cards', AppColors.muted);
    final moves = _bar(tester, 'Your moves', AppColors.amber);
    expect(cards, greaterThan(0));
    expect(moves, closeTo(-2 * cards, 1));
  });

  testWidgets('a change that is even has no bar', (tester) async {
    await _show(tester, const ReviewBars(cards: 0.02, moves: -0.23, rest: 0));
    Finder bar(Color color) =>
        find.byWidgetPredicate((w) => w is ColoredBox && w.color == color);
    expect(bar(AppColors.muted), findsNothing);
    expect(bar(AppColors.amber), findsOneWidget);
  });

  testWidgets('the rest has a bar only from 5 points', (tester) async {
    await _show(tester, const ReviewBars(cards: 0, moves: 0, rest: 0.049));
    expect(find.text('even'), findsNWidgets(2));
    expect(find.text('The rest'), findsNothing);
    await _show(tester, const ReviewBars(cards: 0, moves: 0, rest: -0.05));
    expect(find.text('The rest'), findsOneWidget);
    expect(find.text('−5%'), findsOneWidget);
  });

  testWidgets('the bars have one screen reader label with the numbers', (
    tester,
  ) async {
    await _show(
      tester,
      const ReviewBars(cards: 0.06, moves: -0.23, rest: 0.08),
    );
    expect(
      find.bySemanticsLabel('The cards +6%, Your moves −23%, The rest +8%'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('The cards'), findsNothing);
  });

  testWidgets('the dearest move, what was better, and Show', (tester) async {
    final shown = <CostlyMove>[];
    await _show(tester, _panel(_threeMoves, onShow: shown.add));
    expect(find.text('Move 18'), findsOneWidget);
    expect(find.text('You threw 7♦ −12%'), findsOneWidget);
    expect(find.text('Better: knock with K♦'), findsOneWidget);
    await tester.tap(find.text('Show'));
    expect(shown, [_threeMoves.costly.first]);
  });

  for (final (played, better, you, instead) in [
    (
      'draw stock',
      'take discard 2♣',
      'You drew from the stock',
      'Better: take 2♣',
    ),
    (
      'take discard 2♣',
      'draw stock',
      'You took 2♣',
      'Better: draw from the stock',
    ),
    ('take upcard 2♣', 'pass', 'You took 2♣', 'Better: pass'),
    ('pass', 'take upcard 2♣', 'You passed', 'Better: take 2♣'),
    (
      'knock, discarding K♦',
      'discard 7♣',
      'You knocked with K♦',
      'Better: throw 7♣',
    ),
    ('discard 7♣', 'gin, discarding 7♣', 'You threw 7♣', 'Better: go gin'),
  ]) {
    testWidgets('"$you", "$instead"', (tester) async {
      await _show(
        tester,
        _panel(reviewWith(costly: [(0, played, better, 0.4, 0.45)])),
      );
      expect(find.text('$you −5%'), findsOneWidget);
      expect(find.text(instead), findsOneWidget);
    });
  }

  testWidgets('a costly move below 3 points still has its number', (
    tester,
  ) async {
    await _show(
      tester,
      _panel(reviewWith(costly: [(0, 'pass', 'take upcard 2♣', 0.476, 0.5)])),
    );
    expect(find.text('You passed −2%'), findsOneWidget);
  });

  testWidgets('the other moves unfold', (tester) async {
    final shown = <CostlyMove>[];
    await _show(tester, _panel(_threeMoves, onShow: shown.add));
    final more = find.bySemanticsLabel('2 more moves −10%');
    expect(more, findsOneWidget);
    expect(
      tester.getSemantics(more),
      isSemantics(isButton: true, hasExpandedState: true, isExpanded: false),
    );
    expect(find.text('Move 6'), findsNothing);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(more),
      isSemantics(isButton: true, hasExpandedState: true, isExpanded: true),
    );
    expect(find.text('Move 6'), findsOneWidget);
    expect(find.text('Better: throw K♦'), findsOneWidget);
    await tester.tap(find.text('Show').last);
    expect(shown.single.move, 9);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.text('Move 6'), findsNothing);
  });

  testWidgets('one other move is "1 more move"', (tester) async {
    await _show(
      tester,
      _panel(
        reviewWith(
          costly: [
            (1, 'pass', 'take upcard 2♣', 0.4, 0.5),
            (3, 'discard 7♣', 'discard K♦', 0.4, 0.45),
          ],
        ),
      ),
    );
    expect(find.bySemanticsLabel('1 more move −5%'), findsOneWidget);
  });

  testWidgets(
    'without a costly move it says so, and a hand lost to the cards',
    (tester) async {
      const none = 'No costly move found';
      const cards = 'You lost this hand to the cards.';
      await _show(tester, _panel(reviewWith(cards: -0.05), lost: true));
      expect(find.text(none), findsOneWidget);
      expect(find.text(cards), findsOneWidget);
      expect(find.text('Show'), findsNothing);

      await _show(tester, _panel(reviewWith(cards: -0.04), lost: true));
      expect(find.text(none), findsOneWidget);
      expect(find.text(cards), findsNothing);
      await _show(tester, _panel(reviewWith(cards: -0.3)));
      expect(find.text(none), findsOneWidget);
      expect(find.text(cards), findsNothing);
      await _show(tester, _panel(_threeMoves, lost: true));
      expect(find.text(none), findsNothing);
      expect(find.text(cards), findsNothing);
    },
  );

  testWidgets('with only a progress it says that it checks', (tester) async {
    await _show(tester, _panel(null, progress: 0.4));
    expect(find.text('Review'), findsOneWidget);
    expect(find.text('Checking your moves…'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, 0.4);
  });

  testWidgets('with neither there is no panel', (tester) async {
    await _show(tester, _panel(null));
    expect(find.byType(Text), findsNothing);
    expect(tester.getSize(find.byType(ReviewPanel)).height, 0);
  });

  testWidgets('the cards left in the stock unfold, the next one first', (
    tester,
  ) async {
    // As the engine keeps them: the next one is the last.
    final stock = Card.parseAll('2♣ K♦ 7♥');
    await _show(tester, StockLeft(stock: stock));
    final line = find.bySemanticsLabel('Cards left in the stock 3');
    expect(line, findsOneWidget);
    expect(find.bySemanticsLabel('7♥'), findsNothing);
    await tester.tap(line);
    await tester.pumpAndSettle();
    final left = [
      for (final card in ['7♥', 'K♦', '2♣'])
        tester.getTopLeft(find.bySemanticsLabel(card)).dx,
    ];
    expect(left, [...left]..sort());
  });

  for (final size in [const Size(360, 640), const Size(640, 360)]) {
    for (final textScale in [1.0, 2.0, 3.0]) {
      testWidgets('fits ${size.width.round()}x${size.height.round()} at text '
          'scale $textScale', (tester) async {
        await _show(
          tester,
          Column(
            children: [
              _panel(_threeMoves, lost: true),
              _panel(reviewWith(after: 0, cards: -0.4), lost: true),
              _panel(null, progress: 0.5),
              StockLeft(stock: fullDeck().sublist(20)),
            ],
          ),
          size: size,
          textScale: textScale,
        );
        for (final fold in [
          '2 more moves −10%',
          'Cards left in the stock 32',
        ]) {
          final line = find.bySemanticsLabel(fold);
          await tester.ensureVisible(line);
          await tester.pumpAndSettle();
          expect(tester.getSize(line).height, greaterThanOrEqualTo(44));
          await tester.tap(line);
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
      });
    }
  }
}
