import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/domain/resend_plan.dart';

/// Tries after which the app says it waits for the other side.
const int _triesBeforeBlaming = 3;

/// What a chat says under an own message that waits; null for one that does
/// not. [contact] is the name in a 1:1 chat, null in a group. In a group one
/// is out of nothing waits.
String? waitingText(
  Message row, {
  required DateTime now,
  required bool connected,
  required String? contact,
  bool isOut = false,
}) {
  // A row being tried again keeps its text while it is `sent`.
  final waits =
      row.status == MessageStatus.pending ||
      isHanging(row, now, offline: false);
  if (isOut || !waits) return null;
  if (!connected) return 'Will be sent when you are online';
  if (isNew(row)) return 'Sending…';
  if (row.status != MessageStatus.failed &&
      row.retryCount < _triesBeforeBlaming) {
    return 'Not sent yet, trying again';
  }
  return contact != null
      ? 'Will be sent when $contact is back'
      : 'Will be sent when the others are back';
}
