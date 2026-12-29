/// The signed mailbox requests of the protocol in use: the one place where
/// they differ between protocol 23 and 24.
library;

import 'dart:typed_data';

import 'package:fixnum/fixnum.dart' as fixnum;

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/crypto/mailbox_auth_v24.dart';
import 'package:redpanda_light_client/src/crypto/oh_id.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart'
    hide RoutingAck;

/// Builds and signs the requests of one mailbox. The nonce is the caller's.
abstract interface class MailboxRequests {
  /// Whether a request counts only for one node: the peer is then picked
  /// before signing, and `host`, its fingerprint, is required.
  bool get signsForNode;

  Future<RegisterOhRequest> register(
    List<int> ohId,
    OHKeypair keypair,
    DateTime now,
    DateTime expiresAt,
    Uint8List nonce, {
    required List<int> nodeId,
    Fingerprint? host,
  });

  Future<FetchRequest> fetch(
    OHRegistration oh, {
    required int limit,
    required DateTime now,
    required Uint8List nonce,
    Fingerprint? host,
  });

  Future<AckFetchRequest> ack(
    OHRegistration oh,
    int ackedSequenceId,
    DateTime now,
    Uint8List nonce, {
    Fingerprint? host,
  });

  Future<SubscribeRequest> subscribe(
    OHRegistration oh,
    DateTime now,
    Uint8List nonce, {
    Fingerprint? host,
  });
}

/// Protocol 23: Ed25519 over `[0x02 | CMD_BYTE | fields | timestamp | nonce]`
/// (the 0x02 version prefix is added by [OHKeypair.sign]).
final class MailboxRequestsV23 implements MailboxRequests {
  const MailboxRequestsV23();

  static const int _cmdOutboundRegisterOhReq = 150;
  static const int _cmdOutboundFetchReq = 152;
  static const int _cmdOutboundAckFetchReq = 156;
  static const int _cmdOutboundSubscribeReq = 159;

  @override
  bool get signsForNode => false;

  /// The owner signature (T234) says that the mailbox lives on [nodeId]
  /// until then.
  @override
  Future<RegisterOhRequest> register(
    List<int> ohId,
    OHKeypair keypair,
    DateTime now,
    DateTime expiresAt,
    Uint8List nonce, {
    required List<int> nodeId,
    Fingerprint? host,
  }) async {
    final signingBuffer = BytesBuilder();
    signingBuffer.addByte(_cmdOutboundRegisterOhReq);
    signingBuffer.add(ohId);
    signingBuffer.add(_int64Bytes(expiresAt.millisecondsSinceEpoch));
    signingBuffer.add(_int64Bytes(now.millisecondsSinceEpoch));
    signingBuffer.add(nonce);

    final signature = await keypair.sign(
      Uint8List.fromList(signingBuffer.toBytes()),
    );

    final ownerSignature = await keypair.sign(
      OhId.ownerSigningBytes(
        ohId: ohId,
        nodeId: nodeId,
        expiresAtMs: expiresAt.millisecondsSinceEpoch,
      ),
    );

    return RegisterOhRequest()
      ..ownerSignature = ownerSignature
      ..ohId = ohId
      ..ohAuthPublicKey = keypair.publicKeyBytes
      ..requestedExpiresAt = fixnum.Int64(expiresAt.millisecondsSinceEpoch)
      ..timestampMs = fixnum.Int64(now.millisecondsSinceEpoch)
      ..nonce = nonce
      ..signature = signature;
  }

  @override
  Future<FetchRequest> fetch(
    OHRegistration oh, {
    required int limit,
    required DateTime now,
    required Uint8List nonce,
    Fingerprint? host,
  }) async {
    // [CMD_BYTE(152) | oh_id | timestamp_ms(8 BE) | nonce | limit(4 BE) | cursor(8 BE)]
    final signingBuffer = BytesBuilder();
    signingBuffer.addByte(_cmdOutboundFetchReq);
    signingBuffer.add(oh.ohId);
    signingBuffer.add(_int64Bytes(now.millisecondsSinceEpoch));
    signingBuffer.add(nonce);
    final limitData = ByteData(4);
    limitData.setInt32(0, limit, Endian.big);
    signingBuffer.add(limitData.buffer.asUint8List());
    signingBuffer.add(_int64Bytes(oh.lastCursor));

    final signature = await oh.keypair.sign(
      Uint8List.fromList(signingBuffer.toBytes()),
    );

    final request = FetchRequest()
      ..ohId = oh.ohId
      ..limit = limit
      ..timestampMs = fixnum.Int64(now.millisecondsSinceEpoch)
      ..nonce = nonce
      ..signature = signature;

    if (oh.lastCursor != 0) {
      request.cursor = fixnum.Int64(oh.lastCursor);
    }
    return request;
  }

  @override
  Future<AckFetchRequest> ack(
    OHRegistration oh,
    int ackedSequenceId,
    DateTime now,
    Uint8List nonce, {
    Fingerprint? host,
  }) async {
    // [CMD_BYTE(156) | oh_id | acked_sequence_id(8 BE) | timestamp_ms(8 BE) | nonce]
    final signingBuffer = BytesBuilder();
    signingBuffer.addByte(_cmdOutboundAckFetchReq);
    signingBuffer.add(oh.ohId);
    signingBuffer.add(_int64Bytes(ackedSequenceId));
    signingBuffer.add(_int64Bytes(now.millisecondsSinceEpoch));
    signingBuffer.add(nonce);

    final signature = await oh.keypair.sign(
      Uint8List.fromList(signingBuffer.toBytes()),
    );

    return AckFetchRequest()
      ..ohId = oh.ohId
      ..ackedSequenceId = fixnum.Int64(ackedSequenceId)
      ..timestampMs = fixnum.Int64(now.millisecondsSinceEpoch)
      ..nonce = nonce
      ..signature = signature;
  }

  @override
  Future<SubscribeRequest> subscribe(
    OHRegistration oh,
    DateTime now,
    Uint8List nonce, {
    Fingerprint? host,
  }) async {
    final signingBuffer = BytesBuilder();
    signingBuffer.addByte(_cmdOutboundSubscribeReq);
    signingBuffer.add(oh.ohId);
    signingBuffer.add(_int64Bytes(now.millisecondsSinceEpoch));
    signingBuffer.add(nonce);
    final signature = await oh.keypair.sign(
      Uint8List.fromList(signingBuffer.toBytes()),
    );

    return SubscribeRequest()
      ..ohId = oh.ohId
      ..timestampMs = fixnum.Int64(now.millisecondsSinceEpoch)
      ..nonce = nonce
      ..signature = signature;
  }

  static Uint8List _int64Bytes(int value) =>
      (ByteData(8)..setInt64(0, value)).buffer.asUint8List();
}

/// Protocol 24: `auth_signature` (and `auth_keys` on a register) for the node
/// with the fingerprint `host`; the key and signature fields of protocol 23
/// stay empty, and no owner signature is sent.
final class MailboxRequestsV24 implements MailboxRequests {
  MailboxRequestsV24();

  /// Deriving the keys from the seed once per mailbox is enough.
  final Expando<Future<MailboxRequestSigner>> _signers = Expando();

  Future<MailboxRequestSigner> _signer(OHKeypair keypair) =>
      _signers[keypair] ??= DirectSigner.fromSeed(
        crypto.registry,
        keypair.privateKeyBytes,
      ).then(MailboxRequestSigner.new);

  @override
  bool get signsForNode => true;

  @override
  Future<RegisterOhRequest> register(
    List<int> ohId,
    OHKeypair keypair,
    DateTime now,
    DateTime expiresAt,
    Uint8List nonce, {
    required List<int> nodeId,
    Fingerprint? host,
  }) async {
    final auth = await (await _signer(keypair)).register(
      hostFingerprint: host!.bytes,
      timestampMs: now.millisecondsSinceEpoch,
      nonce: nonce,
      requestedExpiresAtMs: expiresAt.millisecondsSinceEpoch,
    );
    return RegisterOhRequest()
      ..ohId = ohId
      ..requestedExpiresAt = fixnum.Int64(expiresAt.millisecondsSinceEpoch)
      ..timestampMs = fixnum.Int64(now.millisecondsSinceEpoch)
      ..nonce = nonce
      ..mergeFromBuffer(auth.fields);
  }

  @override
  Future<FetchRequest> fetch(
    OHRegistration oh, {
    required int limit,
    required DateTime now,
    required Uint8List nonce,
    Fingerprint? host,
  }) async {
    final cursor = oh.lastCursor;
    final auth = await (await _signer(oh.keypair)).fetch(
      hostFingerprint: host!.bytes,
      timestampMs: now.millisecondsSinceEpoch,
      nonce: nonce,
      limit: limit,
      cursor: cursor,
    );
    final request = FetchRequest()
      ..ohId = oh.ohId
      ..limit = limit
      ..timestampMs = fixnum.Int64(now.millisecondsSinceEpoch)
      ..nonce = nonce
      ..mergeFromBuffer(auth.fields);
    if (cursor != 0) request.cursor = fixnum.Int64(cursor);
    return request;
  }

  @override
  Future<AckFetchRequest> ack(
    OHRegistration oh,
    int ackedSequenceId,
    DateTime now,
    Uint8List nonce, {
    Fingerprint? host,
  }) async {
    final auth = await (await _signer(oh.keypair)).ack(
      hostFingerprint: host!.bytes,
      timestampMs: now.millisecondsSinceEpoch,
      nonce: nonce,
      ackedSequenceId: ackedSequenceId,
    );
    return AckFetchRequest()
      ..ohId = oh.ohId
      ..ackedSequenceId = fixnum.Int64(ackedSequenceId)
      ..timestampMs = fixnum.Int64(now.millisecondsSinceEpoch)
      ..nonce = nonce
      ..mergeFromBuffer(auth.fields);
  }

  @override
  Future<SubscribeRequest> subscribe(
    OHRegistration oh,
    DateTime now,
    Uint8List nonce, {
    Fingerprint? host,
  }) async {
    final auth = await (await _signer(oh.keypair)).subscribe(
      hostFingerprint: host!.bytes,
      timestampMs: now.millisecondsSinceEpoch,
      nonce: nonce,
    );
    return SubscribeRequest()
      ..ohId = oh.ohId
      ..timestampMs = fixnum.Int64(now.millisecondsSinceEpoch)
      ..nonce = nonce
      ..mergeFromBuffer(auth.fields);
  }
}
