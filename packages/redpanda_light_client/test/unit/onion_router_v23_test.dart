import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/garlic/hop_selector.dart';
import 'package:redpanda_light_client/src/garlic/onion_router.dart';
import 'package:redpanda_light_client/src/garlic/onion_router_v23.dart';
import 'package:redpanda_light_client/src/garlic/return_path.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';
import 'package:test/test.dart';

import '../crypto_core/support/test_random_sources.dart';

/// The packets of [OnionRouter23] are those of [GarlicBuilder] byte for byte,
/// with the same random draws.
void main() {
  final router = OnionRouter23(HopSelector(InMemoryPeerRepository()));

  List<GarlicHop> hops(int first) => [
    for (var i = first; i < first + 3; i++)
      GarlicHop(
        nodeId: List.filled(20, i),
        encryptionPublicKey: List.filled(32, i + 40),
      ),
  ];
  final path = OnionPath(hops(1));
  final back = OnionPath(hops(4));
  final ohId = List.filled(20, 9);
  final tag = List.filled(16, 8);
  final payload = List.filled(100, 7);
  final block = ReturnPathBlock(
    ackOhId: ohId,
    ackSessionTag: tag,
    hops: back.hops,
  );
  OnionReturnPath returnPath() =>
      router.returnPath(ackOhId: ohId, ackSessionTag: tag, path: back);

  tearDown(resetCryptoForTesting);

  Future<(Uint8List, List<Uint8List>)> seeded(
    Future<Uint8List> Function() build,
  ) async {
    final random = RecordingRandomSource(SeededRandomSource(5));
    overrideCryptoForTesting(CryptoRoot.standard(random: random));
    return (await build(), random.draws);
  }

  Future<void> same(
    Future<Uint8List> Function() direct,
    Future<Uint8List> Function() routed,
  ) async {
    final (expected, expectedDraws) = await seeded(direct);
    final (actual, draws) = await seeded(routed);
    expect(actual, expected);
    expect(draws, expectedDraws);
  }

  for (final sessionTag in [null, tag]) {
    for (final acked in [false, true]) {
      test('deliver, tagged ${sessionTag != null}, acked $acked', () async {
        await same(
          () => GarlicBuilder.build(
            hops: path.hops,
            ohId: ohId,
            payload: payload,
            sessionTag: sessionTag,
            returnPath: acked ? block : null,
          ),
          () => router.deliver(
            path: path,
            ohId: ohId,
            payload: payload,
            sessionTag: sessionTag,
            returnPath: acked ? returnPath() : null,
          ),
        );
      });
    }
  }

  test('record store', () async {
    await same(
      () => GarlicBuilder.buildRecordStore(
        hops: path.hops,
        kademliaStore: payload,
      ),
      () => router.recordStore(path: path, kademliaStore: payload),
    );
  });

  test('record lookup', () async {
    await same(
      () => GarlicBuilder.buildRecordLookup(
        hops: path.hops,
        recordKey: ohId,
        returnPath: block,
      ),
      () => router.recordLookup(
        path: path,
        recordKey: ohId,
        signerId: const [],
        returnPath: returnPath(),
      ),
    );
  });
}
