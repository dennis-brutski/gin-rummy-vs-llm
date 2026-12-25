import 'package:material_ui/material_ui.dart';

import 'phone_layout.dart';
import 'screen_header.dart';
import 'theme.dart';

/// A part of a [ReplayFrame], `inBar` when it stands in the top bar and must
/// be as small as the bar needs it.
typedef FramePart = Widget Function({required bool inBar});

/// The screen of Replay and Watch match around their [table]: the header with
/// the [title] and [beside], the table, the [controls] and the [counts]. On a
/// phone held sideways, the controls are in the top bar.
class ReplayFrame extends StatelessWidget {
  const ReplayFrame({
    super.key,
    required this.title,
    required this.table,
    this.beside,
    this.barGap = 8,
    this.controls,
    this.counts,
  });

  final String title;

  /// Fills the height that the other parts leave.
  final Widget table;

  /// Stands at the right of the title; in the bar, before the [controls].
  final FramePart? beside;

  /// The space between [beside] and the [controls] in the bar.
  final double barGap;

  /// Null when there is nothing to control.
  final FramePart? controls;

  /// A line about the whole game under the controls. In landscape there is no
  /// room for it here: the table shows it, as `ReplayPanel.footer`.
  final String? counts;

  @override
  Widget build(BuildContext context) {
    final landscape = isLandscapePhone(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: landscape
              ? const EdgeInsets.fromLTRB(16, 10, 16, 8)
              : const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              landscape ? _bar() : _header(),
              const SizedBox(height: 8),
              Expanded(child: table),
              if (!landscape) ..._below(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() => ScreenHeader(title, trailing: beside?.call(inBar: false));

  Widget _bar() {
    final controls = this.controls;
    if (controls == null) return _header();
    return ScreenHeader.bar(
      title,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (beside case final beside?) ...[
            Flexible(child: beside(inBar: true)),
            SizedBox(width: barGap),
          ],
          controls(inBar: true),
        ],
      ),
    );
  }

  /// The controls and the counts, under the table.
  List<Widget> _below() => [
    if (controls case final controls?) ...[
      const SizedBox(height: 8),
      controls(inBar: false),
    ],
    if (counts case final counts?) ...[
      const SizedBox(height: 10),
      Text(
        counts,
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, color: AppColors.muted),
      ),
    ],
  ];
}
