import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// A playback button (`Pause`, `Step forward`); disabled without [onPressed].
/// With [inBar], it is 44x44, to stand in a top bar.
class IconControl extends StatelessWidget {
  const IconControl({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.primary = false,
    this.inBar = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool primary;
  final bool inBar;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      button: true,
      enabled: onPressed != null,
      excludeSemantics: true,
      onTap: onPressed,
      child: SizedBox(
        width: inBar ? 44 : 52,
        height: inBar ? 44 : 48,
        child: IconButton(
          onPressed: onPressed,
          icon: Icon(icon, size: 22),
          style: IconButton.styleFrom(
            backgroundColor: primary ? AppColors.amber : AppColors.surface,
            foregroundColor: primary ? AppColors.onAmber : AppColors.text,
            disabledBackgroundColor: AppColors.surface,
            disabledForegroundColor: AppColors.muted,
            side: primary ? null : const BorderSide(color: AppColors.border),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
      ),
    );
  }
}
