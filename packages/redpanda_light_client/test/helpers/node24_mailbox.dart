/// The mailbox requests of protocol 24, verified as a node does (outbound.proto,
/// `RegisterOhRequest`), for the node of `node24.dart`.
library;

import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/crypto/mailbox_auth_v24.dart';
import 'package:redpanda_light_client/src/crypto/oh_id.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';

import 'node24.dart';

/// What one node was asked about a mailbox, and what it answered.
typedef Node24Request = ({Command24 command, String ohId, Status status});

/// The mailboxes of one node of protocol 24.
final class Node24Mailboxes {
  Node24Mailboxes(Node24 node) : _host = node.identity.fingerprint.bytes {
    node.responder = _answer;
  }

  final List<int> _host;
  final Map<String, DirectIdentity> _stored = {};

  final List<Node24Request> requests = [];

  /// Fills an accepted fetch answer.
  void Function(FetchResponse response)? onFetch;

  /// The requests of [command] that were accepted, by mailbox id (hex).
  List<String> accepted(Command24 command) => [
    for (final r in requests)
      if (r.command == command && r.status == Status.OK) r.ohId,
  ];

  Future<Node24Received?> _answer(int type, Uint8List body) async {
    switch (Command24.values.where((c) => c.byte == type).firstOrNull) {
      case Command24.outboundRegisterOhReq:
        final r = RegisterOhRequest.fromBuffer(body);
        _noProtocol23Fields([
          r.hasOhAuthPublicKey(),
          r.hasSignature(),
          r.hasOwnerSignature(),
        ]);
        final identity = DirectIdentity.fromWire(crypto.registry, [
          for (final key in r.authKeys)
            WireTypedKey(key.algId, Uint8List.fromList(key.key)),
        ]);
        final expiry = r.requestedExpiresAt.toInt();
        var status = HEX.encode(OhId.derive(identity.tlv)) != HEX.encode(r.ohId)
            ? Status.OH_ID_MISMATCH
            : await _verify(
                identity,
                'mailbox register',
                r.ohId,
                r.timestampMs.toInt(),
                r.nonce,
                _int(expiry, 8),
                r.authSignature.writeToBuffer(),
              );
        if (status == Status.OK) _stored[HEX.encode(r.ohId)] = identity;
        requests.add((
          command: Command24.outboundRegisterOhReq,
          ohId: HEX.encode(r.ohId),
          status: status,
        ));
        return _reply(
          Command24.outboundRegisterOhRes,
          (RegisterOhResponse()
                ..status = status
                ..expiresAtMs = r.requestedExpiresAt)
              .writeToBuffer(),
        );
      case Command24.outboundFetchReq:
        final r = FetchRequest.fromBuffer(body);
        _noProtocol23Fields([r.hasSignature()]);
        final status = await _check(
          Command24.outboundFetchReq,
          'mailbox fetch',
          r.ohId,
          r.timestampMs.toInt(),
          r.nonce,
          [..._int(r.limit, 4), ..._int(r.cursor.toInt(), 8)],
          r.authSignature.writeToBuffer(),
        );
        final response = FetchResponse()..status = status;
        if (status == Status.OK) onFetch?.call(response);
        return _reply(Command24.outboundFetchRes, response.writeToBuffer());
      case Command24.outboundAckFetchReq:
        final r = AckFetchRequest.fromBuffer(body);
        _noProtocol23Fields([r.hasSignature()]);
        final status = await _check(
          Command24.outboundAckFetchReq,
          'mailbox ack',
          r.ohId,
          r.timestampMs.toInt(),
          r.nonce,
          _int(r.ackedSequenceId.toInt(), 8),
          r.authSignature.writeToBuffer(),
        );
        return _reply(
          Command24.outboundAckFetchRes,
          (AckFetchResponse()..status = status).writeToBuffer(),
        );
      case Command24.outboundSubscribeReq:
        final r = SubscribeRequest.fromBuffer(body);
        _noProtocol23Fields([r.hasSignature()]);
        final status = await _check(
          Command24.outboundSubscribeReq,
          'mailbox subscribe',
          r.ohId,
          r.timestampMs.toInt(),
          r.nonce,
          const [],
          r.authSignature.writeToBuffer(),
        );
        return _reply(
          Command24.outboundSubscribeRes,
          (SubscribeResponse()..status = status).writeToBuffer(),
        );
      default:
        return null;
    }
  }

  Node24Received _reply(Command24 command, List<int> body) =>
      (type: command.byte, body: Uint8List.fromList(body));

  void _noProtocol23Fields(List<bool> present) {
    if (present.contains(true)) {
      throw StateError('a field of protocol 23 on protocol 24');
    }
  }

  Future<Status> _check(
    Command24 command,
    String context,
    List<int> ohId,
    int timestampMs,
    List<int> nonce,
    List<int> fields,
    List<int> signature,
  ) async {
    final identity = _stored[HEX.encode(ohId)];
    final status = identity == null
        ? Status.NOT_FOUND
        : await _verify(
            identity,
            context,
            ohId,
            timestampMs,
            nonce,
            fields,
            signature,
          );
    requests.add((command: command, ohId: HEX.encode(ohId), status: status));
    return status;
  }

  Future<Status> _verify(
    DirectIdentity identity,
    String context,
    List<int> ohId,
    int timestampMs,
    List<int> nonce,
    List<int> fields,
    List<int> signature,
  ) async {
    final valid = await identity.verify(
      context.codeUnits,
      MailboxRequestSigner.signedMessage(
        tlv: identity.tlv,
        hostFingerprint: _host,
        ohId: ohId,
        timestampMs: timestampMs,
        nonce: nonce,
        fields: fields,
      ),
      parseSignatureBlock(signature),
    );
    return valid ? Status.OK : Status.INVALID_SIGNATURE;
  }

  static List<int> _int(int value, int length) =>
      (ByteData(8)..setInt64(0, value)).buffer.asUint8List(8 - length);
}
