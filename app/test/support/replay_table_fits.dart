import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/ui/replay_hand.dart';
import 'package:gin_app/src/ui/replay_panel.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:material_ui/material_ui.dart' hide Action, Card;

import 'phone_view.dart';

/// Replay or Watch in landscape: nothing overflows, and without scrolling the
/// piles are at the top of the panel at the left, and at the right the
/// [hands] from the top, each in one row that starts at the left. Returns the
/// width of the cards.
double expectLandscapeTable(WidgetTester tester, List<List<Card>> hands) {
  expect(tester.takeException(), isNull);
  final views = find.byType(ReplayHandView);
  expect(views, findsNWidgets(2));
  expect(
    find.ancestor(of: views, matching: find.byType(Scrollable)),
    findsNothing,
  );
  final panel = find.byType(ReplayPanel);
  expectOnScreen(tester, panel);
  final panelRect = tester.getRect(panel);
  expect(panelRect.width, inInclusiveRange(200, 264));
  for (final pile in ['Stock', 'Discard pile']) {
    final f = find.bySemanticsLabel(RegExp('^$pile, '));
    expectOnScreen(tester, f, within: panel);
    expect(tester.getRect(f).top, lessThan(panelRect.top + 20));
  }

  final widths = <double>{};
  for (final (i, hand) in hands.indexed) {
    final view = views.at(i);
    expectOnScreen(tester, view);
    final rects = <Rect>[];
    for (final card in hand) {
      final f = find.descendant(
        of: view,
        matching: find.bySemanticsLabel('$card'),
      );
      expectOnScreen(tester, f, within: view);
      rects.add(tester.getRect(f));
    }
    expect({for (final r in rects) r.top}, hasLength(1), reason: 'one row');
    final viewRect = tester.getRect(view);
    expect(viewRect.left, greaterThan(panelRect.right));
    expect(
      rects.map((r) => r.left).reduce((a, b) => a < b ? a : b),
      closeTo(viewRect.left, 0.01),
    );
    // Rounded: a rect far from the origin is a hair off.
    widths.addAll(rects.map((r) => (r.width * 100).round() / 100));
  }
  expect(
    tester.getRect(views.at(0)).bottom,
    lessThanOrEqualTo(tester.getRect(views.at(1)).top),
  );
  return widths.single;
}
