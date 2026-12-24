import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Gives the test a phone screen of [size] logical pixels, reset after the
/// test.
///
/// The camera cutout and the system bars take [insets] of it.
void setPhoneView(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  double pixelRatio = 1,
  EdgeInsets insets = EdgeInsets.zero,
}) {
  tester.view.physicalSize = size * pixelRatio;
  tester.view.devicePixelRatio = pixelRatio;
  final padding = FakeViewPadding(
    left: insets.left * pixelRatio,
    top: insets.top * pixelRatio,
    right: insets.right * pixelRatio,
    bottom: insets.bottom * pixelRatio,
  );
  tester.view.padding = padding;
  tester.view.viewPadding = padding;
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

/// A phone held sideways, and what its camera cutout and gesture bar take.
const landscapePhone = Size(908, 419);
const landscapeInsets = EdgeInsets.only(left: 38, bottom: 20);

/// The landscape views and text scales every landscape layout is tested at.
const landscapeCases = [
  (size: landscapePhone, insets: landscapeInsets, textScale: 1.0),
  (size: landscapePhone, insets: landscapeInsets, textScale: 1.3),
  (size: Size(640, 360), insets: EdgeInsets.zero, textScale: 1.0),
  (size: Size(640, 360), insets: EdgeInsets.zero, textScale: 1.3),
];

/// Loads the app's fonts, so texts are as wide as on a phone. They stay loaded
/// for the later tests of the file.
Future<void> loadAppFonts(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (final (family, file) in [
      ('Inter', 'Inter'),
      ('Space Grotesk', 'SpaceGrotesk'),
    ]) {
      await (FontLoader(
        family,
      )..addFont(rootBundle.load('assets/fonts/$file.ttf'))).load();
    }
    await Future<void>.delayed(Duration.zero);
  });
  await tester.pump();
}

/// [f] finds one widget, wholly inside the screen's safe area and, with
/// [within], inside that widget too. With [tappable], it is at least 44x44.
void expectOnScreen(
  WidgetTester tester,
  Finder f, {
  Finder? within,
  bool tappable = false,
}) {
  expect(f, findsOneWidget);
  final view = tester.view;
  final ratio = view.devicePixelRatio;
  final padding = view.padding;
  var area = EdgeInsets.fromLTRB(
    padding.left / ratio,
    padding.top / ratio,
    padding.right / ratio,
    padding.bottom / ratio,
  ).deflateRect(Offset.zero & view.physicalSize / ratio);
  if (within != null) area = area.intersect(tester.getRect(within));
  final r = tester.getRect(f);
  expect(area.expandToInclude(r), area, reason: '$f at $r is outside $area');
  if (tappable) {
    expect(r.width, greaterThanOrEqualTo(44), reason: '$f');
    expect(r.height, greaterThanOrEqualTo(44), reason: '$f');
  }
}
