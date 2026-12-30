import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/repositories/conversation_preview_repository.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/shared/app_theme.dart';

/// Longest text taken into a one-line preview; the rest is cut anyway.
const _maxPreviewChars = 200;

/// [text] on one line: line breaks and runs of blanks become one space.
String singleLine(String text) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return flat.length > _maxPreviewChars
      ? flat.substring(0, _maxPreviewChars)
      : flat;
}

/// The line for a message: [text] with who said it in front, if that is
/// not obvious (own message, group member).
String messageLine({
  required String text,
  bool outgoing = false,
  bool fromGroupMember = false,
  String? senderName,
}) {
  final line = singleLine(text);
  if (outgoing) return 'You: $line';
  if (fromGroupMember) return '${senderName ?? 'Unknown member'}: $line';
  return line;
}

/// Subtitle of an overview row: the newest message, or a hint when there is
/// none yet. One line, cut with an ellipsis.
class LastMessagePreview extends ConsumerWidget {
  final LastMessage? message;

  const LastMessagePreview({super.key, required this.message});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final message = this.message;
    final String line;
    if (message == null) {
      line = 'No messages yet';
    } else if (message.changeOfGroup case final groupId?) {
      // Empty until the names are there, rather than wrong ones.
      final names = ref.watch(groupNamesProvider(groupId)).value;
      line = names == null
          ? ''
          : singleLine(
              groupLineText(message.content, names).replaceAll('\n', ', '),
            );
    } else if (message.sender case (
      :final groupId,
      :final memberId,
    ) when !message.outgoing) {
      final names = ref.watch(groupNamesProvider(groupId)).value;
      line = names == null
          ? ''
          : messageLine(
              text: message.content,
              fromGroupMember: true,
              senderName: names.of(memberId, message.senderName),
            );
    } else {
      line = messageLine(text: message.content, outgoing: message.outgoing);
    }
    return Text(line, maxLines: 1, overflow: TextOverflow.ellipsis);
  }
}

/// Subtitle of a row with a text typed but not sent.
class DraftPreview extends StatelessWidget {
  final String text;

  const DraftPreview(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        TextSpan(
          text: 'Draft: ',
          style: TextStyle(color: AppColors.of(context).warn),
        ),
        TextSpan(text: singleLine(text)),
      ],
    ),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );
}
