import 'package:redpanda_light_client/src/domain/state_update.dart';

/// What one chat reported while receiving, to be stored as one. Nothing about
/// it is confirmed to anybody before [RedPandaClient.confirmReceived].
class ReceivedBatch extends StateUpdate {
  /// Random: a late answer to a former worker matches nothing.
  final String id;

  /// Channel or group id.
  final String channelId;
  final List<StateUpdate> updates;

  const ReceivedBatch({
    required this.id,
    required this.channelId,
    required this.updates,
  });

  @override
  // It is the batch, not a part of one.
  String? get batchChannelId => null;
}
