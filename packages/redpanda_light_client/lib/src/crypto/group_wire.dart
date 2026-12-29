/// The sealed control as it lies in a mailbox: `length | control | signature`,
/// sealed for one member.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_control.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/group_history.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';

/// [control] framed and signed for [groupId].
Future<Uint8List> signGroupControl(
  Uint8List control, {
  required Uint8List signSeed,
  required String groupId,
}) async {
  final signer = crypto.signatures.signer;
  final signature = await signer.sign(signer.privateKeyFromBytes(signSeed), [
    ...utf8.encode(groupId),
    ...control,
  ]);
  final length = ByteData(4)..setUint32(0, control.length);
  return (BytesBuilder()
        ..add(length.buffer.asUint8List())
        ..add(control)
        ..add(signature))
      .toBytes();
}

/// [signed] sealed for every one in [to] but [me], member id → box.
Future<Map<String, Uint8List>> sealGroupControl(
  Uint8List signed,
  Iterable<GroupMemberInfo> to, {
  required String me,
  required String groupId,
}) async => {
  for (final m in to)
    if (m.memberIdHex != me)
      m.memberIdHex: await GroupCryptoSession.seal(
        signed,
        memberX25519Pub: HEX.decode(m.x25519PubHex),
        groupId: groupId,
      ),
};

/// What a box holds. Its signature is not checked yet, see [signerOf].
typedef OpenedControl = ({
  Uint8List signed,
  Uint8List control,
  Uint8List signature,
  GroupControl decoded,
});

Future<OpenedControl> openGroupControl(
  List<int> payload, {
  required Uint8List x25519Priv,
  required String groupId,
}) async {
  final signed = await GroupCryptoSession.unseal(
    payload,
    myX25519Priv: x25519Priv,
    groupId: groupId,
  );
  final sigLength = crypto.signatures.signatureLength;
  if (signed.length < 4 + sigLength ||
      4 + ByteData.sublistView(signed, 0, 4).getUint32(0) + sigLength !=
          signed.length) {
    throw const FormatException('sealed control: bad framing');
  }
  final control = Uint8List.sublistView(signed, 4, signed.length - sigLength);
  return (
    signed: signed,
    control: control,
    signature: Uint8List.sublistView(signed, signed.length - sigLength),
    decoded: GroupControl.decode(control),
  );
}

/// Whoever of those who come into question signed [opened].
Future<String?> signerOf(OpenedControl opened, GroupHistory history) async {
  final rotation = opened.decoded.keyRotation;
  final notice = opened.decoded.removalNotice;
  final named = rotation?.signerIdHex;
  final candidates = named != null
      ? {named}
      : <String>{
          ...?history
              .record(rotation?.parentId ?? notice?.parentId ?? '')
              ?.adminIds,
          for (final r in history.path) ...r.adminIds,
          for (final m in rotation?.members ?? const <GroupMemberInfo>[])
            if (m.isAdmin) m.memberIdHex,
          if (notice != null)
            for (final r in history.records)
              for (final m in r.members) m.memberIdHex,
        };
  final verifier = crypto.signatures.verifier;
  for (final id in candidates) {
    try {
      if (await verifier.verify(verifier.publicKeyFromBytes(HEX.decode(id)), [
        ...utf8.encode(history.groupId),
        ...opened.control,
      ], opened.signature)) {
        return id;
      }
    } catch (_) {
      // Not a key at all.
    }
  }
  return null;
}
