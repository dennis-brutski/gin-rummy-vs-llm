import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// A playback button (`Pause`, `Step forward`); disabled without [onPressed].
class IconControl extends StatelessWidget {
  const IconControl({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.primary = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      button: true,
      enabled: onPressed != null,
      excludeSemantics: true,
      onTap: onPressed,
      child: SizedBox(
        width: 52,
        height: 48,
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
