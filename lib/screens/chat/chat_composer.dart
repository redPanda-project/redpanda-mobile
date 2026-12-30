import 'dart:math' show max;

import 'package:material_ui/material_ui.dart';
import 'package:redpanda/shared/app_theme.dart';

/// The bar below the messages. It stands above the keyboard and the home
/// indicator; the list takes the room that is left.
class ChatBottomBar extends StatelessWidget {
  final Widget child;

  /// Height of what stands above the messages: status bar and header.
  final double above;

  const ChatBottomBar({super.key, required this.above, required this.child});

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final room = MediaQuery.sizeOf(context).height - above - keyboard;
    return Padding(
      // A scaffold does not lift its bottom bar over the keyboard.
      padding: EdgeInsets.only(bottom: keyboard),
      child: ConstrainedBox(
        // Room is left for the messages and a snack bar.
        constraints: BoxConstraints(maxHeight: max(72, room * 0.6)),
        child: SafeArea(
          minimum: const EdgeInsets.only(bottom: 8),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: child,
          ),
        ),
      ),
    );
  }
}

class ChatComposer extends StatelessWidget {
  final TextEditingController controller;
  final VoidCallback onSend;

  const ChatComposer({
    super.key,
    required this.controller,
    required this.onSend,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(26),
      borderSide: BorderSide(color: color),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: TextField(
              controller: controller,
              minLines: 1,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              style: TextStyle(fontSize: 16, color: colors.ink),
              decoration: InputDecoration(
                hintText: 'Message',
                filled: true,
                fillColor: colors.theirs,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 14,
                ),
                enabledBorder: border(Colors.transparent),
                focusedBorder: border(colors.accent),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          tooltip: 'Send',
          style: IconButton.styleFrom(
            backgroundColor: colors.accent,
            foregroundColor: colors.onAccent,
            fixedSize: const Size(52, 52),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
          ),
          icon: const Icon(Icons.arrow_upward_rounded),
          onPressed: onSend,
        ),
      ],
    );
  }
}

/// Takes the composer's place once this device is out of the group.
class OutNotice extends StatelessWidget {
  final String text;

  const OutNotice(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: colors.theirs,
        borderRadius: BorderRadius.circular(26),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(color: colors.ink),
      ),
    );
  }
}
