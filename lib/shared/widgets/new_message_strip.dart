import 'package:material_ui/material_ui.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/widgets/chat_avatar.dart';

/// The strip that slides in at the top when a message arrives in a chat that
/// is not on screen. Only looks: showing, hiding and navigation are done by
/// the host. Opaque, dark over the pale pages and pale over the dark ones, so
/// that it stands out.
class NewMessageStrip extends StatelessWidget {
  final String title;
  final String body;

  /// The chat the strip stands for; null when it stands for several.
  final String? conversationId;
  final bool isGroup;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  const NewMessageStrip({
    super.key,
    required this.title,
    required this.body,
    this.conversationId,
    this.isGroup = false,
    required this.onTap,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final chat = conversationId;
    return Semantics(
      liveRegion: true,
      button: true,
      label: 'New message, $title, $body',
      excludeSemantics: true,
      onTap: onTap,
      onDismiss: onDismiss,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Material(
            color: colors.strip,
            elevation: 8,
            shadowColor: Colors.black54,
            borderRadius: BorderRadius.circular(22),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    if (chat != null)
                      ChatAvatar(
                        conversationId: chat,
                        label: title,
                        isGroup: isGroup,
                        size: 44,
                      )
                    else
                      SizedBox.square(
                        dimension: 44,
                        child: Icon(
                          Icons.forum_outlined,
                          color: colors.onStrip,
                        ),
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: colors.onStrip,
                            ),
                          ),
                          Text(
                            body,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              color: colors.onStripSoft,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
