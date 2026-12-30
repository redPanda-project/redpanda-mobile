import 'package:material_ui/material_ui.dart';
import 'package:redpanda/shared/app_theme.dart';

/// The colour of a chat, the same on every start and device: it follows from
/// the conversation id alone.
Color contactColor(String conversationId) {
  var sum = 0;
  for (final unit in conversationId.codeUnits) {
    sum = (sum * 31 + unit) & 0x3fffffff;
  }
  return AppColors.contacts[sum % AppColors.contacts.length];
}

/// The round picture of a chat: the first letter of its name, a group icon for
/// groups. The name stands next to it, so screen readers skip it.
class ChatAvatar extends StatelessWidget {
  final String conversationId;
  final String label;
  final bool isGroup;
  final double size;

  const ChatAvatar({
    super.key,
    required this.conversationId,
    required this.label,
    this.isGroup = false,
    this.size = 52,
  });

  @override
  Widget build(BuildContext context) {
    final letter = label.trim().characters.take(1).toString().toUpperCase();
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: contactColor(conversationId),
          shape: BoxShape.circle,
        ),
        child: isGroup || letter.isEmpty
            ? Icon(
                isGroup ? Icons.group_outlined : Icons.person_outline,
                size: size / 2,
                color: AppColors.onContact,
              )
            : Text(
                letter,
                // The circle does not grow with the system font.
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  color: AppColors.onContact,
                  fontSize: size * 0.44,
                  fontWeight: FontWeight.w600,
                  height: 1,
                ),
              ),
      ),
    );
  }
}
