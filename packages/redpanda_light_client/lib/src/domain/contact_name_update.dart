import 'package:redpanda_light_client/src/domain/state_update.dart';

/// Longest name of a sender in bytes: a longer one is neither sent nor taken.
const int maxSenderNameBytes = 128;

/// The contact of [channelId] named itself [name], as received: not yet
/// cleaned. It precedes what the same message brought.
class ContactNameUpdate extends StateUpdate {
  final String channelId;
  final String name;

  const ContactNameUpdate({required this.channelId, required this.name});

  @override
  String? get batchChannelId => channelId;
}
