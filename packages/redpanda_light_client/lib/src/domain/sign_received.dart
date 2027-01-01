import 'package:redpanda_light_client/src/domain/sign.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';

/// A sign of the contact of [conversationId] was fetched.
class SignReceived extends StateUpdate {
  final String conversationId;

  /// The message id of the sign (hex).
  final String id;

  /// When the mailbox got it.
  final int receivedAtMs;

  /// The time the sender names.
  final int sentAtMs;

  final Sign sign;

  const SignReceived({
    required this.conversationId,
    required this.id,
    required this.receivedAtMs,
    required this.sentAtMs,
    required this.sign,
  });

  @override
  String? get batchChannelId => conversationId;
}
