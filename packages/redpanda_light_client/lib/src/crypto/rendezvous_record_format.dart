/// The channel rendezvous record in the DHT, the one place where it differs by
/// protocol. The content is the same on both.
library;

import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/channel_rendezvous.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/dht_record_v24.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:redpanda_light_client/src/generated/commands.pb.dart';

/// Where a lookup finds the record of one UTC day. [signerId] is empty on
/// protocol 23, where [recordKey] alone names the record.
typedef RendezvousAddress = ({Uint8List recordKey, Uint8List signerId});

/// A record that passed every check of its format.
typedef OpenedRendezvousRecord = ({
  int timestampMs,
  List<RendezvousEntry> entries,
});

abstract interface class RendezvousRecordFormat {
  /// The address of the record of [secret] for the UTC day of [atMs].
  Future<RendezvousAddress> address(List<int> secret, int atMs);

  /// The serialized `KademliaStore` carrying [entries].
  Future<Uint8List> store(
    List<int> secret,
    List<RendezvousEntry> entries,
    int timestampMs,
  );

  /// The record in the `KademliaStore` of a lookup answer, or null if it is
  /// not the channel's one, was changed or is too old. [askedAtMs] is the time
  /// whose [address] the lookup asked for.
  Future<OpenedRendezvousRecord?> open(
    List<int> secret,
    List<int> store, {
    required int askedAtMs,
    required int nowMs,
  });
}

/// Protocol 23: the self-certifying KadContent record.
final class RendezvousRecordFormat23 implements RendezvousRecordFormat {
  const RendezvousRecordFormat23();

  @override
  Future<RendezvousAddress> address(List<int> secret, int atMs) async => (
    recordKey: await ChannelRendezvous.rendezvousKademliaId(secret, atMs),
    signerId: Uint8List(0),
  );

  @override
  Future<Uint8List> store(
    List<int> secret,
    List<RendezvousEntry> entries,
    int timestampMs,
  ) async {
    final signed = await ChannelRendezvous.buildSignedRecord(
      secret,
      entries,
      timestampMs,
    );
    return KademliaStore(
      timestamp: Int64(signed.timestampMs),
      publicKey: signed.publicKey,
      content: signed.content,
      signature: signed.signature,
    ).writeToBuffer();
  }

  /// Reconstructs a [SignedRendezvousRecord] from `KademliaStore` proto bytes.
  static SignedRendezvousRecord record(List<int> storeBytes) {
    final store = KademliaStore.fromBuffer(storeBytes);
    return SignedRendezvousRecord(
      timestampMs: store.timestamp.toInt(),
      publicKey: store.publicKey,
      content: store.content,
      signature: store.signature,
    );
  }

  @override
  Future<OpenedRendezvousRecord?> open(
    List<int> secret,
    List<int> store, {
    required int askedAtMs,
    required int nowMs,
  }) => openSigned(secret, record(store), nowMs);

  Future<OpenedRendezvousRecord?> openSigned(
    List<int> secret,
    SignedRendezvousRecord record,
    int nowMs,
  ) async {
    if (!await ChannelRendezvous.verifyRecord(record)) return null;
    if (nowMs - record.timestampMs > ChannelRendezvous.maxRecordAgeMs) {
      return null; // stale (TTL)
    }
    // Pin the record key: only the keypair derived from THIS channel's secret
    // may sign our rendezvous record. verifyRecord is self-certifying (checks
    // against the record's own embedded key), so without the pin a node could
    // re-sign a captured legitimate ciphertext under a throwaway key with a
    // rolled-forward timestamp and defeat the newest-wins ordering. Runs after
    // the cheaper signature/TTL checks so junk answers fail before the key
    // derivation this pin needs.
    final expectedPub = await ChannelRendezvous.recordPublicExport(secret);
    if (!constantTimeEquals(record.publicKey, expectedPub)) return null;
    return _decrypted(secret, record.timestampMs, record.content);
  }
}

/// Protocol 24: a [DhtRecordV24] of kind channel, with location and signer of
/// the day of its timestamp.
final class RendezvousRecordFormat24 implements RendezvousRecordFormat {
  const RendezvousRecordFormat24();

  @override
  Future<RendezvousAddress> address(List<int> secret, int atMs) async {
    final day = DhtRecordV24.dayOf(atMs);
    final signer = await DhtRecordV24.signer(
      crypto.registry,
      DhtRecordKind.channel,
      secret,
      day,
    );
    return (
      recordKey: DhtRecordV24.locationOf(
        crypto.registry,
        DhtRecordKind.channel,
        secret,
        day,
      ),
      signerId: signer.identity.signerId,
    );
  }

  @override
  Future<Uint8List> store(
    List<int> secret,
    List<RendezvousEntry> entries,
    int timestampMs,
  ) async {
    final record = await DhtRecordV24.create(
      crypto.registry,
      kind: DhtRecordKind.channel,
      secret: secret,
      content: await ChannelRendezvous.encryptRecordContent(secret, entries),
      timestampMs: timestampMs,
    );
    // KademliaStore { DhtRecord record = 6; }
    return encodeFieldEntries(6, [record.encoded]);
  }

  @override
  Future<OpenedRendezvousRecord?> open(
    List<int> secret,
    List<int> store, {
    required int askedAtMs,
    required int nowMs,
  }) async {
    final message = KademliaStore.fromBuffer(store);
    if (!message.hasRecord()) return null;
    final record = await DhtRecordV24.find(
      crypto.registry,
      message.record.writeToBuffer(),
      kind: DhtRecordKind.channel,
      secret: secret,
      day: DhtRecordV24.dayOf(askedAtMs),
      nowMs: nowMs,
    );
    if (record == null) return null;
    return _decrypted(secret, record.timestampMs, record.content);
  }
}

Future<OpenedRendezvousRecord?> _decrypted(
  List<int> secret,
  int timestampMs,
  Uint8List content,
) async {
  try {
    return (
      timestampMs: timestampMs,
      entries: await ChannelRendezvous.decryptRecordContent(secret, content),
    );
  } catch (_) {
    return null; // wrong key / tampered / malformed
  }
}
