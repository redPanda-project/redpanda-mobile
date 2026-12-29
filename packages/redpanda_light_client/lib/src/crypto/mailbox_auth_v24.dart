/// The signatures of the five mailbox requests of protocol 24 (outbound.proto,
/// `RegisterOhRequest`). Java: `MailboxRequestsV24`.
library;

import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/crypto/oh_id.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';

/// The bytes a signed request carries in `auth_keys` and `auth_signature`.
final class MailboxAuthV24 {
  /// The values of `auth_keys`, encoded `TypedKey`s; only a register has them.
  final List<Uint8List> authKeys;

  /// The value of `auth_signature`, an encoded `SignatureBlock`.
  final Uint8List authSignature;

  /// The signed message.
  final Uint8List message;

  /// Both fields as protobuf of the request they were signed for: merge them
  /// into it (`mergeFromBuffer`).
  final Uint8List fields;

  MailboxAuthV24._(
    this.authKeys,
    this.authSignature,
    this.message,
    this.fields,
  );
}

/// Signs the requests of one mailbox to one node. Every request counts only
/// for the node with [hostFingerprint], so the peer is picked before signing.
final class MailboxRequestSigner {
  static const int hostFingerprintLength = 32;
  static const int minNonceLength = 16;
  static const int maxNonceLength = 32;

  final DirectSigner signer;

  /// The id of the mailbox of [signer] on protocol 24:
  /// `SHA-256("redpanda.oh.v1" ‖ tlv)[0..20]`.
  final Uint8List ohId;

  MailboxRequestSigner(this.signer)
    : ohId = OhId.derive(signer.identity.tlv).asUnmodifiableView();

  Future<MailboxAuthV24> register({
    required List<int> hostFingerprint,
    required int timestampMs,
    required List<int> nonce,
    required int requestedExpiresAtMs,
  }) => _sign(
    'mailbox register',
    hostFingerprint,
    timestampMs,
    nonce,
    _u64(requestedExpiresAtMs),
    signatureField: 9,
    keysField: 8,
  );

  Future<MailboxAuthV24> fetch({
    required List<int> hostFingerprint,
    required int timestampMs,
    required List<int> nonce,
    required int limit,
    required int cursor,
  }) => _sign('mailbox fetch', hostFingerprint, timestampMs, nonce, [
    ..._u32(limit),
    ..._u64(cursor),
  ], signatureField: 7);

  Future<MailboxAuthV24> ack({
    required List<int> hostFingerprint,
    required int timestampMs,
    required List<int> nonce,
    required int ackedSequenceId,
  }) => _sign(
    'mailbox ack',
    hostFingerprint,
    timestampMs,
    nonce,
    _u64(ackedSequenceId),
    signatureField: 6,
  );

  Future<MailboxAuthV24> revoke({
    required List<int> hostFingerprint,
    required int timestampMs,
    required List<int> nonce,
  }) => _sign(
    'mailbox revoke',
    hostFingerprint,
    timestampMs,
    nonce,
    const [],
    signatureField: 5,
  );

  Future<MailboxAuthV24> subscribe({
    required List<int> hostFingerprint,
    required int timestampMs,
    required List<int> nonce,
  }) => _sign(
    'mailbox subscribe',
    hostFingerprint,
    timestampMs,
    nonce,
    const [],
    signatureField: 5,
  );

  Future<MailboxAuthV24> _sign(
    String context,
    List<int> hostFingerprint,
    int timestampMs,
    List<int> nonce,
    List<int> requestFields, {
    required int signatureField,
    int? keysField,
  }) async {
    final message = signedMessage(
      tlv: signer.identity.tlv,
      hostFingerprint: hostFingerprint,
      ohId: ohId,
      timestampMs: timestampMs,
      nonce: nonce,
      fields: requestFields,
    );
    final signature = encodeSignatureBlock(
      await signer.sign(latin1Bytes(context), message),
    );
    final keys = [
      if (keysField != null)
        for (final key in signer.identity.toWire()) key.encode(),
    ];
    return MailboxAuthV24._(
      List.unmodifiable(keys),
      signature,
      message,
      Uint8List.fromList([
        if (keysField != null) ...encodeFieldEntries(keysField, keys),
        ...encodeFieldEntries(signatureField, [signature]),
      ]),
    );
  }

  /// `u16(len tlv) ‖ tlv ‖ host fingerprint ‖ oh_id ‖ i64 timestamp_ms ‖
  /// u8(len nonce) ‖ nonce ‖ fields`. Throws [ArgumentError] for lengths
  /// outside the lengths of outbound.proto.
  static Uint8List signedMessage({
    required List<int> tlv,
    required List<int> hostFingerprint,
    required List<int> ohId,
    required int timestampMs,
    required List<int> nonce,
    required List<int> fields,
  }) {
    if (hostFingerprint.length != hostFingerprintLength ||
        ohId.length != OhId.length ||
        nonce.length < minNonceLength ||
        nonce.length > maxNonceLength) {
      throw ArgumentError('not the lengths of a mailbox request');
    }
    return Uint8List.fromList([
      tlv.length >> 8,
      tlv.length & 0xff,
      ...tlv,
      ...hostFingerprint,
      ...ohId,
      ..._u64(timestampMs),
      nonce.length,
      ...nonce,
      ...fields,
    ]);
  }

  static Uint8List _u32(int value) =>
      (ByteData(4)..setUint32(0, value)).buffer.asUint8List();

  static Uint8List _u64(int value) =>
      (ByteData(8)..setInt64(0, value)).buffer.asUint8List();
}
