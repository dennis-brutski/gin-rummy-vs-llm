import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/main.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_device_services.dart';
import 'support/fake_model_store.dart';

void main() {
  test('colours match the spec', () {
    expect(AppColors.ground, const Color(0xFF0E1A16));
    expect(AppColors.surface, const Color(0xFF132520));
    expect(AppColors.surfaceAlt, const Color(0xFF12241E));
    expect(AppColors.border, const Color(0xFF24382F));
    expect(AppColors.text, const Color(0xFFEDEAE0));
    expect(AppColors.muted, const Color(0xFF9FB0A6));
    expect(AppColors.amber, const Color(0xFFE8B04B));
    expect(AppColors.onAmber, const Color(0xFF1A1408));
    expect(AppColors.teal, const Color(0xFF7FC8D8));
    expect(AppColors.cardFace, const Color(0xFFF7F4EC));
    expect(AppColors.suitRed, const Color(0xFFC8323C));
    expect(AppColors.suitBlack, const Color(0xFF1B1F24));
    expect(AppColors.cardBack, const Color(0xFF1E4B52));
  });

  test('theme uses the ground colour and Space Grotesk headlines', () {
    final theme = buildTheme();
    expect(theme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, AppColors.ground);
    final t = theme.textTheme;
    for (final style in [
      t.headlineLarge,
      t.headlineMedium,
      t.headlineSmall,
      t.titleLarge,
      t.titleMedium,
      t.titleSmall,
    ]) {
      expect(style?.fontFamily, 'Space Grotesk');
    }
    expect(t.bodyMedium?.fontFamily, 'Inter');
    expect(t.labelLarge?.fontFamily, 'Inter');
  });

  test('filled buttons are amber and at least 44 px', () {
    final style = buildTheme().filledButtonTheme.style!;
    expect(style.backgroundColor?.resolve({}), AppColors.amber);
    expect(style.foregroundColor?.resolve({}), AppColors.onAmber);
    final min = style.minimumSize!.resolve({})!;
    expect(min.height, greaterThanOrEqualTo(44));
    expect(min.width, greaterThanOrEqualTo(44));
  });

  testWidgets('app shows the placeholder home title', (tester) async {
    final device = FakeDeviceServices();
    addTearDown(device.dispose);
    await tester.pumpWidget(
      GinApp(
        models: FakeModelStore(),
        games: MemoryGameStore(),
        device: device,
      ),
    );
    expect(find.text('Gin Rummy\nvs Local AI'), findsOneWidget);
  });
}
