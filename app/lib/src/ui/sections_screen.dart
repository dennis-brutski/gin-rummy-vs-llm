import 'package:material_ui/material_ui.dart';

import 'screen_header.dart';
import 'theme.dart';

/// A page to read: a back button, [title] and [sections], which scroll.
class SectionsScreen extends StatelessWidget {
  const SectionsScreen({
    super.key,
    required this.title,
    required this.sections,
  });

  final String title;

  /// Each section's heading and bullets.
  final List<(String, List<String>)> sections;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: ScreenHeader(title),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                children: [
                  for (final (heading, bullets) in sections) ...[
                    const SizedBox(height: 20),
                    Text(
                      heading,
                      style: const TextStyle(
                        fontFamily: 'Space Grotesk',
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: AppColors.text,
                      ),
                    ),
                    for (final b in bullets) ...[
                      const SizedBox(height: 6),
                      _Bullet(b),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  const _Bullet(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(fontSize: 14, height: 1.45, color: AppColors.text);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: Text('•  ', style: style.copyWith(color: AppColors.muted)),
        ),
        Expanded(child: Text(text, style: style)),
      ],
    );
  }
}
