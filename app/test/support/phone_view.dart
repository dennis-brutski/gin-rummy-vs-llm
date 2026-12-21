import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Gives the test a phone screen of [size] logical pixels, reset after the
/// test.
void setPhoneView(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  double pixelRatio = 1,
}) {
  tester.view.physicalSize = size * pixelRatio;
  tester.view.devicePixelRatio = pixelRatio;
  addTearDown(tester.view.reset);
}

/// [home] in a [MaterialApp] with the app's theme. With [textScale] set, it
/// replaces the platform's text scale.
Widget themedApp(
  Widget home, {
  double? textScale,
  GlobalKey<NavigatorState>? navigatorKey,
}) => MaterialApp(
  navigatorKey: navigatorKey,
  theme: buildTheme(),
  builder: textScale == null
      ? null
      : (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
  home: home,
);

/// Pumps [home] in a [themedApp]; the arguments are the same.
Future<void> pumpThemed(
  WidgetTester tester,
  Widget home, {
  double? textScale,
  GlobalKey<NavigatorState>? navigatorKey,
}) => tester.pumpWidget(
  themedApp(home, textScale: textScale, navigatorKey: navigatorKey),
);
