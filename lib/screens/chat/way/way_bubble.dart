import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:redpanda/domain/way_view.dart';
import 'package:redpanda/shared/app_theme.dart';

/// The callout of one part of the picture; a tap closes it.
class WayBubble extends StatelessWidget {
  final Callout callout;
  final VoidCallback onClose;

  /// Its place when read aloud.
  final double order;

  const WayBubble(
    this.callout, {
    super.key,
    required this.order,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final soft = TextStyle(color: colors.onStripSoft);
    final strong = TextStyle(
      color: colors.onStrip,
      fontWeight: FontWeight.bold,
    );
    return Semantics(
      liveRegion: true,
      container: true,
      button: true,
      onTapHint: 'close',
      sortKey: OrdinalSortKey(order),
      onTap: onClose,
      child: GestureDetector(
        // One node with the words and the action, not two.
        excludeFromSemantics: true,
        onTap: onClose,
        child: Container(
          key: const Key('way-callout'),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colors.strip,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(callout.title, style: strong),
              for (final (label, value) in callout.rows)
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 16,
                  children: [
                    Text(label, style: soft),
                    Text(value, style: strong),
                  ],
                ),
              if (callout.text != null) ...[
                const SizedBox(height: 6),
                Text(callout.text!, style: TextStyle(color: colors.onStrip)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
