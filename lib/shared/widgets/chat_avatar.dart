import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/repositories/chat_light_repository.dart';
import 'package:redpanda/shared/app_theme.dart';

/// The gradient of a chat: that of its light, [palette], and without one it
/// follows from the conversation id alone, the same on every start and device.
(Color, Color) contactColors(String conversationId, {int? palette}) {
  var sum = 0;
  for (final unit in conversationId.codeUnits) {
    sum = (sum * 31 + unit) & 0x3fffffff;
  }
  return AppColors.contacts[(palette ?? sum) % AppColors.contacts.length];
}

/// The round picture of a chat: the first letter of its name, a group icon for
/// groups. The name stands next to it, so screen readers skip it.
class ChatAvatar extends ConsumerWidget {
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
  Widget build(BuildContext context, WidgetRef ref) {
    // The own picture has no chat, so no light.
    final light = conversationId.isEmpty
        ? null
        : ref.watch(
            chatLightsProvider.select(
              (lights) => lights.value?[conversationId],
            ),
          );
    final (top, bottom) = contactColors(conversationId, palette: light);
    final letter = label.trim().characters.take(1).toString().toUpperCase();
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [top, bottom],
          ),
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
