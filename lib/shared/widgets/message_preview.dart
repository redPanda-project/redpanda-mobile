import 'package:flutter/material.dart';
import 'package:redpanda/repositories/conversation_preview_repository.dart';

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
class LastMessagePreview extends StatelessWidget {
  final LastMessage? message;

  const LastMessagePreview({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    final message = this.message;
    return Text(
      message == null
          ? 'No messages yet'
          : messageLine(
              text: message.content,
              outgoing: message.outgoing,
              fromGroupMember: message.fromGroupMember,
              senderName: message.senderName,
            ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}
