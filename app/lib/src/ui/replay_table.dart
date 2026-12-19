import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'replay_hand.dart';
import 'replay_panel.dart';

/// Two hands with a [ReplayPanel] between them, as Replay and Watch match
/// show them: the widest cards that leave the panel room for the piles, and
/// scrolling when none do.
class ReplayTable extends StatelessWidget {
  const ReplayTable({
    super.key,
    required this.top,
    required this.panel,
    required this.bottom,
  });

  /// The upper hand, its cards the given width wide.
  final ReplayHandView Function(double cardWidth) top;
  final ReplayPanel panel;

  /// The lower hand, its cards the given width wide.
  final ReplayHandView Function(double cardWidth) bottom;

  /// The widths the cards may have, the first that fits is used.
  static const _cardWidths = [52.0, 46.0, 40.0];

  /// The space between the panel and the hand below it.
  static const double _gap = 4;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final least = ReplayPanel.minHeight(context);
        double left(double cardWidth) =>
            constraints.maxHeight -
            2 * ReplayHandView.heightOf(context, cardWidth) -
            _gap;
        final cardWidth = _cardWidths.firstWhere(
          (w) => left(w) >= least,
          orElse: () => _cardWidths.last,
        );
        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            top(cardWidth),
            SizedBox(height: math.max(least, left(cardWidth)), child: panel),
            const SizedBox(height: _gap),
            bottom(cardWidth),
          ],
        );
        return left(cardWidth) >= least
            ? content
            : SingleChildScrollView(child: content);
      },
    );
  }
}
