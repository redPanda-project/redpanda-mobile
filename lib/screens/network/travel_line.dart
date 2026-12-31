import 'package:material_ui/material_ui.dart';
import 'package:redpanda/shared/app_theme.dart';

/// You - relays - mailbox - Contact. Without a number of relays: how many a
/// message takes depends on the nodes at hand.
class TravelLine extends StatelessWidget {
  const TravelLine({super.key});

  static const _stops = [
    (Icons.smartphone, 'You', true),
    (Icons.hub_outlined, 'relays', false),
    (Icons.mail_outline, 'mailbox', false),
    (Icons.smartphone, 'Contact', true),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    Widget circle(IconData icon, bool end) => Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: end ? colors.accent : colors.fill,
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: 22, color: end ? colors.onAccent : colors.accent),
    );
    Text label(String text) => Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 13, color: colors.ink),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
      child: LayoutBuilder(
        builder: (context, box) {
          // Too narrow for the words side by side: one below the other.
          if (MediaQuery.textScalerOf(context).scale(13) * 20 > box.maxWidth) {
            return Column(
              children: [
                for (final (icon, text, end) in _stops)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        circle(icon, end),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: label(text),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, (icon, text, end)) in _stops.indexed) ...[
                if (i > 0)
                  Expanded(
                    child: Container(
                      height: 2,
                      margin: const EdgeInsets.only(top: 21),
                      color: colors.line,
                    ),
                  ),
                // The outer two are as wide as they are, so that their circles
                // stand at the edges of the page.
                SizedBox(
                  width: i == 0 || i == _stops.length - 1
                      ? null
                      : box.maxWidth * 0.2,
                  child: Column(
                    children: [
                      circle(icon, end),
                      const SizedBox(height: 6),
                      label(text),
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
