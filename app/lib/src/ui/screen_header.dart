import 'package:material_ui/material_ui.dart';

import 'screen_back_button.dart';
import 'theme.dart';

/// A `Back` button, the screen's [title] and, when given, [trailing] at the
/// right.
class ScreenHeader extends StatelessWidget {
  const ScreenHeader(this.title, {super.key, this.trailing}) : _isBar = false;

  /// With a screen's controls in [trailing]: they take the width they need,
  /// and the title is shortened first.
  const ScreenHeader.bar(this.title, {super.key, required this.trailing})
    : _isBar = true;

  final String title;

  /// At most 190 wide, so that the title keeps some room; in a bar, as wide as
  /// the bar allows.
  final Widget? trailing;

  final bool _isBar;

  static const double _gap = 12;

  @override
  Widget build(BuildContext context) {
    if (!_isBar) return _row(190);
    // The bar keeps its height, so its text cannot grow without end.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: LayoutBuilder(
        builder: (context, constraints) =>
            _row(constraints.maxWidth - 44 - 2 * _gap),
      ),
    );
  }

  Widget _row(double maxTrailing) {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          const ScreenBackButton(),
          const SizedBox(width: _gap),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: 'Space Grotesk',
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: AppColors.text,
              ),
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: _gap),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxTrailing),
              child: trailing,
            ),
          ],
        ],
      ),
    );
  }
}
