import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Unsent composer text per conversation id. Kept in memory only, so that
/// leaving a chat page (also when a new-message strip takes the user to
/// another chat) does not lose what was typed. Never written to disk or log.
class MessageDrafts extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => const {};

  void set(String conversationId, String text) {
    final next = {...state};
    if (text.isEmpty) {
      next.remove(conversationId);
    } else {
      next[conversationId] = text;
    }
    state = next;
  }
}

final messageDraftsProvider =
    NotifierProvider<MessageDrafts, Map<String, String>>(MessageDrafts.new);
