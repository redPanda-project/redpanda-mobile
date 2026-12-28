import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/garlic/onion_packet_v24.dart';

/// Why [openOnionLayerV24] opened nothing.
enum OnionRejection { malformed, unknownSuite, degenerateKey, openFails }

final class OnionRejected implements Exception {
  final OnionRejection reason;

  OnionRejected(this.reason);

  @override
  String toString() => 'OnionRejected: ${reason.name}';
}

/// Opens the layer of a protocol-24 packet as a relay does. The app relays
/// nothing: this is for tests and vectors.
///
/// Throws [OnionRejected]; [findSuite] is the registry's lookup of the shipped
/// onion suites.
@visibleForTesting
Future<Uint8List> openOnionLayerV24(
  List<int> packet,
  PrivateKey hopKey,
  OnionSuite? Function(SuiteId) findSuite,
) async {
  Never reject(OnionRejection reason) => throw OnionRejected(reason);
  final data = Uint8List.fromList(packet);
  if (data.length < 3 || data[0] != OnionPacketV24.version) {
    reject(OnionRejection.malformed);
  }
  final suite = findSuite(SuiteId.readFrom(data, 1));
  if (suite == null) reject(OnionRejection.unknownSuite);
  if (data.length != suite.cellSize) reject(OnionRejection.malformed);

  var offset = OnionPacketV24.prefixLength;
  Uint8List take(int length) => data.sublist(offset, offset += length);
  final nextHop = data.sublist(offset - GarlicHop.nodeIdLength, offset);
  final nonce = take(suite.aead.nonceLength);
  final ephemeral = take(suite.dh.publicKeyLength);
  final length = ByteData.sublistView(take(4)).getUint32(0);
  if (length < OnionPacketV24.minCiphertextLength(suite) ||
      length > OnionPacketV24.maxCiphertextLength(suite)) {
    reject(OnionRejection.malformed);
  }
  final shared = await suite.dh.agree(
    hopKey,
    suite.dh.publicKeyFromBytes(ephemeral),
  );
  if (OnionPacketV24.isDegenerate(shared)) {
    reject(OnionRejection.degenerateKey);
  }
  try {
    return await suite.aead.open(
      await OnionPacketV24.layerKey(suite, shared, ephemeral),
      nonce,
      take(length),
      OnionPacketV24.associatedData(suite, nextHop),
    );
  } on AeadAuthenticationException {
    reject(OnionRejection.openFails);
  }
}
