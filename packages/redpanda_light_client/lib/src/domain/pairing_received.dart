import 'dart:typed_data';

import 'package:redpanda_light_client/src/domain/state_update.dart';

/// A message of the comparison of words arrived from the contact of
/// [channelId]; exactly one of [commit] and [nonce] is set. It follows the
/// ratchet state update of the same fetch, which holds the binding.
class PairingReceived extends StateUpdate {
  final String channelId;
  final Uint8List? commit;
  final Uint8List? nonce;

  const PairingReceived({required this.channelId, this.commit, this.nonce});

  @override
  String? get batchChannelId => channelId;
}
