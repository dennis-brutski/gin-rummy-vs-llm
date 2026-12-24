import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'phone_layout.dart';
import 'replay_hand.dart';
import 'replay_panel.dart';

/// Two hands with a [ReplayPanel] between them, as Replay and Watch match
/// show them: the widest cards that leave the panel room for the piles, and
/// scrolling when none do. On a phone held sideways, the panel is at the left
/// and the hands beside it, one above the other.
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
  static const _landscapeCardWidths = [62.0, 52.0, 46.0, 40.0];

  /// The space between the panel and the hand below it.
  static const double _gap = 4;

  /// The least space between the two hands in landscape.
  static const double _handGap = 8;

  @override
  Widget build(BuildContext context) =>
      isLandscapePhone(context) ? _landscape() : _portrait();

  Widget _landscape() {
    return LayoutBuilder(
      builder: (context, constraints) {
        double needed(double cardWidth) =>
            2 * ReplayHandView.heightOf(context, cardWidth) + _handGap;
        final cardWidth = _landscapeCardWidths.firstWhere(
          (w) => needed(w) <= constraints.maxHeight,
          orElse: () => _landscapeCardWidths.last,
        );
        final fits = needed(cardWidth) <= constraints.maxHeight;
        final content = SizedBox(
          height: math.max(needed(cardWidth), constraints.maxHeight),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                // On a narrow phone the panel gives way to the hands.
                width: (constraints.maxWidth * 0.32).clamp(200.0, 264.0),
                child: panel,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [top(cardWidth), bottom(cardWidth)],
                ),
              ),
            ],
          ),
        );
        return fits ? content : SingleChildScrollView(child: content);
      },
    );
  }

  Widget _portrait() {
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

/// The screen around a [ReplayTable] on a phone held sideways: the [header]
/// with the controls, and the [body] in the rest of the height.
class ReplayLandscape extends StatelessWidget {
  const ReplayLandscape({super.key, required this.header, required this.body});

  final Widget header;
  final Widget body;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            const SizedBox(height: 8),
            Expanded(child: body),
          ],
        ),
      ),
    ),
  );
}
