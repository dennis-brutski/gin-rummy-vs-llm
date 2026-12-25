import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/ui/thinking_chip.dart';
import 'package:material_ui/material_ui.dart';

import 'support/phone_view.dart';

void main() {
  for (final compact in [false, true]) {
    testWidgets('the ${compact ? 'compact' : 'full'} chip keeps its width '
        'while the seconds count up', (tester) async {
      await loadAppFonts(tester);

      Future<double> widthAt(int tenths) async {
        await pumpThemed(
          tester,
          Scaffold(
            body: Center(
              child: ThinkingChip(
                Duration(milliseconds: tenths * 100),
                compact: compact,
              ),
            ),
          ),
        );
        expect(find.textContaining('${tenths / 10}s'), findsOneWidget);
        return tester.getSize(find.byType(ThinkingChip)).width;
      }

      final oneDigit = await widthAt(11);
      expect(await widthAt(44), moreOrLessEquals(oneDigit, epsilon: 0.01));
      final twoDigits = await widthAt(111);
      expect(await widthAt(444), moreOrLessEquals(twoDigits, epsilon: 0.01));
    });
  }
}
