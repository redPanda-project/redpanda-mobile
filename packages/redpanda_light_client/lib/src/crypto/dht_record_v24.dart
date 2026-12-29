/// The DHT record of protocol 24 (commands.proto, `DhtRecord`). Java:
/// `im.redpanda.dht.DhtRecordV24`.
library;

import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';

/// What a record is about. Its secret is the channel secret or the oh_id.
enum DhtRecordKind {
  channel(1, Duration(hours: 50)),
  mailbox(2, Duration(hours: 26));

  const DhtRecordKind(this.code, this.maxAge);

  final int code;

  /// The oldest record a searcher takes.
  final Duration maxAge;

  int contentLength(SuiteRegistry registry) => switch (this) {
    channel => registry.dhtRecordLimits.channelRecordBytes,
    mailbox => registry.dhtRecordLimits.mailboxRecordBytes,
  };
}

/// A record that is built and signed here or has passed every check of
/// [read]; its [encoded] form is canonical.
final class DhtRecordV24 {
  static const int locationLength = 20;

  static const String _signatureContext = 'dht record';

  final DhtRecordKind kind;
  final Uint8List location;
  final int timestampMs;
  final Uint8List content;

  /// Of the keys that signed the record.
  final Uint8List signerId;

  /// The `DhtRecord` message.
  final Uint8List encoded;

  DhtRecordV24._(
    this.kind,
    this.location,
    this.timestampMs,
    this.content,
    this.signerId,
    this.encoded,
  );

  /// The day of a timestamp that is not negative: UTC days since 1970.
  static int dayOf(int timestampMs) =>
      timestampMs ~/ Duration.millisecondsPerDay;

  /// Where the record of [secret] is on [day].
  static Uint8List locationOf(
    SuiteRegistry registry,
    DhtRecordKind kind,
    List<int> secret,
    int day,
  ) => _hash(
    registry,
    'redpanda.dht.location.v24',
    kind,
    secret,
    day,
  ).sublist(0, locationLength);

  /// The seed of the keys that sign the record of [secret] on [day].
  static Uint8List signerSeed(
    SuiteRegistry registry,
    DhtRecordKind kind,
    List<int> secret,
    int day,
  ) => _hash(registry, 'redpanda.dht.signer.v24', kind, secret, day);

  /// Who signs the record of [secret] on [day].
  static Future<DirectSigner> signer(
    SuiteRegistry registry,
    DhtRecordKind kind,
    List<int> secret,
    int day,
  ) => DirectSigner.fromSeed(registry, signerSeed(registry, kind, secret, day));

  static Uint8List _hash(
    SuiteRegistry registry,
    String prefix,
    DhtRecordKind kind,
    List<int> secret,
    int day,
  ) => registry.fixedPurposeDigest(FixedPurpose.fingerprint).hash([
    ...latin1Bytes(prefix),
    kind.code,
    ...(ByteData(4)..setUint32(0, day)).buffer.asUint8List(),
    ...secret,
  ]);

  /// `u16(len tlv) ‖ tlv ‖ u8 kind ‖ location ‖ i64 timestamp_ms ‖ content`.
  static Uint8List signedMessage(
    DirectIdentity identity,
    DhtRecordKind kind,
    List<int> location,
    int timestampMs,
    List<int> content,
  ) => Uint8List.fromList([
    identity.tlv.length >> 8,
    identity.tlv.length & 0xff,
    ...identity.tlv,
    kind.code,
    ...location,
    ...(ByteData(8)..setInt64(0, timestampMs)).buffer.asUint8List(),
    ...content,
  ]);

  /// The signed record of [secret] for the day of [timestampMs]. Throws
  /// [ArgumentError] for content of another length than the kind's or a
  /// negative timestamp.
  static Future<DhtRecordV24> create(
    SuiteRegistry registry, {
    required DhtRecordKind kind,
    required List<int> secret,
    required List<int> content,
    required int timestampMs,
  }) async {
    if (timestampMs < 0 || content.length != kind.contentLength(registry)) {
      throw ArgumentError('not a DHT record of kind ${kind.name}');
    }
    final own = Uint8List.fromList(content);
    final day = dayOf(timestampMs);
    final location = locationOf(registry, kind, secret, day);
    final keys = await signer(registry, kind, secret, day);
    final identity = keys.identity;
    final block = await keys.sign(
      latin1Bytes(_signatureContext),
      signedMessage(identity, kind, location, timestampMs, own),
    );
    return _of(identity, kind, location, timestampMs, own, block);
  }

  static DhtRecordV24 _of(
    DirectIdentity identity,
    DhtRecordKind kind,
    Uint8List location,
    int timestampMs,
    Uint8List content,
    SignatureBlock block,
  ) => DhtRecordV24._(
    kind,
    location.asUnmodifiableView(),
    timestampMs,
    content.asUnmodifiableView(),
    identity.signerId,
    WireDhtRecord(
      kind: kind.code,
      location: location,
      timestampMs: timestampMs,
      keys: identity.toWire(),
      content: content,
      signature: wireSignatures(block),
    ).encode().asUnmodifiableView(),
  );

  /// The record of a `DhtRecord` message, or null if it is not a valid one.
  /// That says nothing about whose record it is or how old: a searcher uses
  /// [find].
  static Future<DhtRecordV24?> read(
    SuiteRegistry registry,
    List<int> message,
  ) async {
    try {
      final wire = WireDhtRecord.parse(message);
      final kind = DhtRecordKind.values
          .where((k) => k.code == wire.kind)
          .firstOrNull;
      if (kind == null ||
          wire.location.length != locationLength ||
          wire.timestampMs < 0 ||
          wire.content.length != kind.contentLength(registry)) {
        return null;
      }
      final identity = DirectIdentity.fromWire(registry, wire.keys);
      final block = signatureBlock(wire.signature);
      final valid = await identity.verify(
        latin1Bytes(_signatureContext),
        signedMessage(
          identity,
          kind,
          wire.location,
          wire.timestampMs,
          wire.content,
        ),
        block,
      );
      if (!valid) return null;
      return _of(
        identity,
        kind,
        wire.location,
        wire.timestampMs,
        wire.content,
        block,
      );
    } on MalformedCryptoMessageException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// The record in [message] if it is the one of [secret] on [day] and not
  /// older than [DhtRecordKind.maxAge] at [nowMs], else null. As for protocol
  /// 23, a searcher does not refuse a record dated ahead of its clock.
  static Future<DhtRecordV24?> find(
    SuiteRegistry registry,
    List<int> message, {
    required DhtRecordKind kind,
    required List<int> secret,
    required int day,
    required int nowMs,
  }) async {
    final wanted = locationOf(registry, kind, secret, day);
    final keys = await signer(registry, kind, secret, day);
    final record = await read(registry, message);
    if (record == null ||
        record.kind != kind ||
        !constantTimeEquals(record.location, wanted) ||
        !constantTimeEquals(record.signerId, keys.identity.signerId) ||
        nowMs - record.timestampMs > kind.maxAge.inMilliseconds) {
      return null;
    }
    return record;
  }
}
