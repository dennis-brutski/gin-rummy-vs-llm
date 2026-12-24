import 'package:material_ui/material_ui.dart';

/// Whether the screen is a phone held sideways, too low for the portrait
/// layout: wider than high, and less than 600 logical pixels high.
bool isLandscapePhone(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return size.width > size.height && size.height < 600;
}
