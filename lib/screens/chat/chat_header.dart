import 'dart:math' show max;

import 'package:material_ui/material_ui.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/widgets/chat_avatar.dart';

/// Back, picture, name with a line under it, and the menu.
class ChatHeader extends StatelessWidget implements PreferredSizeWidget {
  final String conversationId;
  final String name;
  final bool isGroup;
  final String? status;

  /// Entries of the menu; no menu without any.
  final Map<String, VoidCallback> menu;

  /// Tapping the name.
  final VoidCallback? onTap;

  /// Room for both lines, which grows with the system font.
  final double height;

  ChatHeader({
    super.key,
    required this.conversationId,
    required this.name,
    this.isGroup = false,
    this.status,
    this.menu = const {},
    this.onTap,
    required TextScaler textScaler,
  }) : height = heightFor(textScaler);

  /// With a large system font the line under the name takes up to three lines.
  static int _statusLines(TextScaler textScaler) =>
      textScaler.scale(10) > 13 ? 3 : 1;

  static double heightFor(TextScaler textScaler) =>
      max(64, textScaler.scale(26 + 16.0 * _statusLines(textScaler)) + 16);

  @override
  Size get preferredSize => Size.fromHeight(height);

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return AppBar(
      backgroundColor: colors.header,
      foregroundColor: colors.ink,
      toolbarHeight: height,
      titleSpacing: 0,
      leading: IconButton(
        tooltip: 'Back',
        icon: const Icon(Icons.arrow_back),
        onPressed: () => Navigator.of(context).maybePop(),
      ),
      title: InkWell(
        onTap: onTap,
        child: Row(
          children: [
            ChatAvatar(
              conversationId: conversationId,
              label: name,
              isGroup: isGroup,
              size: 40,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                      color: colors.ink,
                    ),
                  ),
                  if (status != null)
                    Text(
                      status!,
                      maxLines: _statusLines(MediaQuery.textScalerOf(context)),
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colors.ink,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (menu.isNotEmpty)
          PopupMenuButton<String>(
            tooltip: 'More',
            icon: const Icon(Icons.more_vert),
            onSelected: (entry) => menu[entry]?.call(),
            itemBuilder: (context) => [
              for (final entry in menu.keys)
                PopupMenuItem(value: entry, child: Text(entry)),
            ],
          ),
      ],
    );
  }
}
