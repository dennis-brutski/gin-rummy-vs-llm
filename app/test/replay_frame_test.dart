import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/ui/replay_frame.dart';
import 'package:material_ui/material_ui.dart';

import 'support/phone_view.dart';

const _table = ValueKey('table');

/// Shows a frame whose parts say whether they are made for the bar.
Future<void> _show(
  WidgetTester tester, {
  bool landscape = false,
  bool hasControls = true,
  String? counts,
}) async {
  setPhoneView(tester, size: landscape ? landscapePhone : const Size(390, 844));
  await pumpThemed(
    tester,
    ReplayFrame(
      title: 'Title',
      beside: hasControls ? ({required inBar}) => Text('beside $inBar') : null,
      controls: hasControls
          ? ({required inBar}) => Text('controls $inBar')
          : null,
      counts: counts,
      table: const SizedBox.expand(key: _table),
    ),
  );
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('upright, the table is between the header and the controls, the '
      'counts last', (tester) async {
    await _show(tester, counts: 'counts');
    expect(find.bySemanticsLabel('Back'), findsOneWidget);
    final title = tester.getRect(find.text('Title'));
    final beside = tester.getRect(find.text('beside false'));
    final table = tester.getRect(find.byKey(_table));
    final controls = tester.getRect(find.text('controls false'));
    final counts = tester.getRect(find.text('counts'));
    expect(beside.left, greaterThanOrEqualTo(title.right));
    expect(beside.bottom, lessThanOrEqualTo(table.top));
    expect((table.left, table.right), (16, 374));
    expect(controls.top, table.bottom + 8);
    expect(counts.top, controls.bottom + 10);
    expect(counts.bottom, 844 - 16);
  });

  testWidgets('upright without controls, the table takes the rest', (
    tester,
  ) async {
    await _show(tester, hasControls: false);
    expect(find.text('Title'), findsOneWidget);
    expect(tester.getRect(find.byKey(_table)).bottom, 844 - 16);
  });

  testWidgets('sideways, the controls are in the bar and the counts are left '
      'to the table', (tester) async {
    await _show(tester, landscape: true, counts: 'counts');
    final beside = tester.getRect(find.text('beside true'));
    final table = tester.getRect(find.byKey(_table));
    final controls = tester.getRect(find.text('controls true'));
    expect(controls.left, greaterThan(beside.right));
    expect(controls.right, landscapePhone.width - 16);
    expect(controls.bottom, lessThanOrEqualTo(table.top));
    expect(table.bottom, landscapePhone.height - 8);
    expect(find.text('counts'), findsNothing);
  });

  testWidgets('sideways without controls, the header has the title only', (
    tester,
  ) async {
    await _show(tester, landscape: true, hasControls: false);
    expect(find.text('Title'), findsOneWidget);
    expect(
      tester.getRect(find.byKey(_table)).bottom,
      landscapePhone.height - 8,
    );
  });
}
