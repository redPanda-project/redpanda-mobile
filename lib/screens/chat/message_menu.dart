import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The sheet of a long press on a message. [onReply] is null where nothing can
/// be answered; a message without text has nothing to copy.
void showMessageMenu(
  BuildContext context, {
  required String text,
  required VoidCallback? onReply,
  required VoidCallback onInfo,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) {
      Widget entry(IconData icon, String label, VoidCallback then) => ListTile(
        leading: Icon(icon),
        title: Text(label),
        onTap: () {
          Navigator.of(sheetContext).pop();
          then();
        },
      );
      return SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (onReply != null) entry(Icons.reply, 'Reply', onReply),
              if (text.isNotEmpty)
                entry(Icons.copy, 'Copy', () {
                  unawaited(Clipboard.setData(ClipboardData(text: text)));
                }),
              entry(Icons.info_outline, 'Info', onInfo),
            ],
          ),
        ),
      );
    },
  );
}
