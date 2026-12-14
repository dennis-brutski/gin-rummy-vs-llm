import 'package:material_ui/material_ui.dart';

/// The "Midnight felt" palette (spec, Visual design).
abstract final class AppColors {
  static const Color ground = Color(0xFF0E1A16);
  static const Color surface = Color(0xFF132520);
  static const Color surfaceAlt = Color(0xFF12241E);
  static const Color border = Color(0xFF24382F);
  static const Color text = Color(0xFFEDEAE0);
  static const Color muted = Color(0xFF9FB0A6);
  static const Color amber = Color(0xFFE8B04B);
  static const Color onAmber = Color(0xFF1A1408);
  static const Color teal = Color(0xFF7FC8D8);
  static const Color cardFace = Color(0xFFF7F4EC);
  static const Color suitRed = Color(0xFFC8323C);
  static const Color suitBlack = Color(0xFF1B1F24);
  static const Color cardBack = Color(0xFF1E4B52);

  /// The line under a meld in your hand, and its `Set` or `Run` label.
  static const Color meldLine = Color(0xFF7FC8A0);
  static const Color meldLabel = Color(0xFFA9DDBE);

  /// The line under a loose group in your hand.
  static const Color looseLine = Color(0xFF3A5247);
}

const _display = 'Space Grotesk';
const _body = 'Inter';
const _minTap = Size(44, 44);

/// The app's dark theme: Inter text, Space Grotesk headlines and titles.
ThemeData buildTheme() {
  final base = ThemeData(
    brightness: Brightness.dark,
    fontFamily: _body,
    scaffoldBackgroundColor: AppColors.ground,
    colorScheme: const ColorScheme.dark(
      primary: AppColors.amber,
      onPrimary: AppColors.onAmber,
      secondary: AppColors.teal,
      onSecondary: AppColors.ground,
      surface: AppColors.surface,
      onSurface: AppColors.text,
      surfaceContainer: AppColors.surfaceAlt,
      outline: AppColors.border,
      onSurfaceVariant: AppColors.muted,
      error: AppColors.suitRed,
    ),
  );
  final text = base.textTheme.apply(
    bodyColor: AppColors.text,
    displayColor: AppColors.text,
  );
  TextStyle? display(TextStyle? s) => s?.copyWith(fontFamily: _display);
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
  return base.copyWith(
    textTheme: text.copyWith(
      displayLarge: display(text.displayLarge),
      displayMedium: display(text.displayMedium),
      displaySmall: display(text.displaySmall),
      headlineLarge: display(text.headlineLarge),
      headlineMedium: display(text.headlineMedium),
      headlineSmall: display(text.headlineSmall),
      titleLarge: display(text.titleLarge),
      titleMedium: display(text.titleMedium),
      titleSmall: display(text.titleSmall),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.amber,
        foregroundColor: AppColors.onAmber,
        minimumSize: _minTap,
        shape: shape,
        textStyle: const TextStyle(
          fontFamily: _body,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.text,
        side: const BorderSide(color: AppColors.border),
        minimumSize: _minTap,
        shape: shape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.amber,
        minimumSize: _minTap,
      ),
    ),
  );
}
