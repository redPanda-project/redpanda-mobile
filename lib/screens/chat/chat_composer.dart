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

  /// Null while sending waits.
  final VoidCallback? onSend;

  /// "Send a picture", where pictures can be sent.
  final VoidCallback? onPicture;

  const ChatComposer({
    super.key,
    required this.controller,
    required this.onSend,
    this.onPicture,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(22),
      borderSide: BorderSide(color: color),
    );
    // The button stands in the field. It is smaller to see than to tap, which
    // takes the 2 above and below the field as well.
    // Beside one line of a large font the button stands in its middle.
    final line = MediaQuery.textScalerOf(context).scale(17) * 1.3;
    final lift = max(0.0, (line + 22 - 44) / 2);
    final field = Stack(
      alignment: Alignment.bottomRight,
      children: [
        Padding(
          padding: const EdgeInsets.all(2),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: TextField(
              controller: controller,
              minLines: 1,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              style: TextStyle(fontSize: 17, height: 1.3, color: colors.ink),
              decoration: InputDecoration(
                hintText: 'Message',
                isDense: true,
                filled: true,
                fillColor: colors.bg,
                contentPadding: const EdgeInsets.fromLTRB(16, 11, 48, 11),
                enabledBorder: border(colors.line),
                focusedBorder: border(colors.accent),
              ),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.only(bottom: lift),
          child: IconButton(
            tooltip: 'Send',
            style: IconButton.styleFrom(
              backgroundColor: colors.mine,
              foregroundColor: colors.onMine,
              fixedSize: const Size(36, 36),
              minimumSize: const Size(36, 36),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            icon: const Icon(Icons.arrow_upward_rounded, size: 22),
            onPressed: onSend,
          ),
        ),
      ],
    );
    if (onPicture == null) return field;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Padding(
          padding: EdgeInsets.only(bottom: lift),
          child: IconButton(
            tooltip: 'Send a picture',
            style: IconButton.styleFrom(
              backgroundColor: colors.fill,
              foregroundColor: colors.soft,
              fixedSize: const Size(44, 44),
              minimumSize: const Size(44, 44),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            icon: const Icon(Icons.photo_camera_outlined, size: 22),
            onPressed: onPicture,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(child: field),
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
