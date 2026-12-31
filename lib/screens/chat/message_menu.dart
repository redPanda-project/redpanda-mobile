import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/domain/reaction_choices.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart'
    show ReactionKind;

/// The sheet of a long press on a message. [onReply] is null where nothing can
/// be answered and [onReact] where nothing can be said to it, [own] is what
/// was; a message without text has nothing to copy.
void showMessageMenu(
  BuildContext context, {
  required String text,
  required VoidCallback? onReply,
  required VoidCallback onInfo,
  ReactionKind? own,
  ValueChanged<ReactionKind>? onReact,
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
              if (onReact != null)
                _ReactionRow(
                  own: own,
                  onTap: (kind) {
                    Navigator.of(sheetContext).pop();
                    onReact(kind);
                  },
                ),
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

class _ReactionRow extends StatelessWidget {
  final ReactionKind? own;
  final ValueChanged<ReactionKind> onTap;

  const _ReactionRow({required this.own, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
      child: Row(
        children: [
          for (final MapEntry(key: kind, value: choice)
              in reactionChoices.entries)
            Expanded(
              child: Semantics(
                button: true,
                selected: kind == own,
                label: choice.name,
                child: InkResponse(
                  onTap: () => onTap(kind),
                  child: Container(
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: kind == own ? colors.line : null,
                    ),
                    // A picture to tap, not text: it keeps its size.
                    child: ExcludeSemantics(
                      child: Text(
                        choice.sign,
                        textScaler: TextScaler.noScaling,
                        style: const TextStyle(fontSize: 28),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
