import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// A teal bubble with a model's reason [text], if any, and below it its [move].
class ReasonBubble extends StatelessWidget {
  const ReasonBubble({
    super.key,
    required this.name,
    required this.text,
    this.move,
    this.maxLines = 3,
    this.moveMaxLines = 1,
  });

  /// Who gave the reason; read out only.
  final String name;
  final String? text;
  final String? move;

  /// Cuts [text] off after this many lines; null shows all of it.
  final int? maxLines;

  /// Cuts [move] off after this many lines.
  final int moveMaxLines;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$name: ${[?text, ?move].join(', ')}',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.ground,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.teal.withValues(alpha: 0.25)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(
                Icons.chat_bubble_outline_rounded,
                size: 16,
                color: AppColors.teal,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (text case final text?)
                    Text(
                      text,
                      maxLines: maxLines,
                      overflow: maxLines == null ? null : TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        color: AppColors.teal,
                      ),
                    ),
                  if (move != null)
                    Padding(
                      padding: EdgeInsets.only(top: text == null ? 0 : 4),
                      child: Text(
                        move!,
                        maxLines: moveMaxLines,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.muted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
