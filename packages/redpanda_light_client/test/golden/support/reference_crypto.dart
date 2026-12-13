/// Reference cryptography for the golden tests (T189 / MS-CA phase 1).
///
/// Everything in here talks to `package:cryptography` and `package:crypto`
/// directly and never to the code under test, so the golden tests keep an
/// independent second opinion on every byte while the light client's crypto
/// moves behind ports. HKDF is written out by hand from RFC 5869 over HMAC
/// (`package:crypto`) instead of using a ready-made HKDF class, so the
/// reference does not share that code path with the production adapter.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart' as ref;

final ref.X25519 _x25519 = ref.X25519();
final ref.Ed25519 _ed25519 = ref.Ed25519();
final ref.AesGcm _aesGcm = ref.AesGcm.with256bits();

/// Lowercase hex of [bytes].
String hex(List<int> bytes) {
  final sb = StringBuffer();
  for (final b in bytes) {
    sb.write((b & 0xff).toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

/// Bytes of a hex string (upper or lower case).
Uint8List unhex(String s) {
  if (s.length.isOdd) throw FormatException('odd hex length: ${s.length}');
  final out = Uint8List(s.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(s.substring(2 * i, 2 * i + 2), radix: 16);
  }
  return out;
}

/// Deterministic test bytes: `out[i] = (start + i * step) mod 256`.
Uint8List pattern(int length, int start, [int step = 1]) {
  return Uint8List.fromList(
    List<int>.generate(length, (i) => (start + i * step) & 0xff),
  );
}

/// Concatenation of byte lists.
Uint8List cat(List<List<int>> parts) {
  final out = BytesBuilder();
  for (final p in parts) {
    out.add(p);
  }
  return out.toBytes();
}

/// Unsigned 32-bit big-endian.
Uint8List u32(int value) {
  final d = ByteData(4)..setUint32(0, value);
  return d.buffer.asUint8List();
}

/// 64-bit big-endian.
Uint8List u64(int value) {
  final d = ByteData(8)..setInt64(0, value);
  return d.buffer.asUint8List();
}

/// ASCII bytes of a protocol label.
Uint8List ascii(String s) => Uint8List.fromList(latin1.encode(s));

/// SHA-256.
Uint8List refSha256(List<int> data) =>
    Uint8List.fromList(hash.sha256.convert(data).bytes);

Uint8List _hmacSha256(List<int> key, List<int> data) =>
    Uint8List.fromList(hash.Hmac(hash.sha256, key).convert(data).bytes);

/// HKDF-SHA256 (RFC 5869), extract-then-expand. An empty [salt] is the RFC's
/// "not provided" case (HashLen zero bytes; identical as an HMAC key).
Uint8List refHkdf({
  required List<int> ikm,
  required List<int> salt,
  required String info,
  required int length,
}) {
  final prk = _hmacSha256(salt.isEmpty ? Uint8List(32) : salt, ikm);
  final infoBytes = ascii(info);
  final out = BytesBuilder();
  var previous = Uint8List(0);
  var counter = 1;
  while (out.length < length) {
    previous = _hmacSha256(prk, [...previous, ...infoBytes, counter]);
    out.add(previous);
    counter++;
  }
  return Uint8List.sublistView(out.toBytes(), 0, length);
}

/// X25519 public key for a 32-byte private key.
Future<Uint8List> refX25519Public(List<int> privateKey) async {
  final pair = await _x25519.newKeyPairFromSeed(privateKey);
  return Uint8List.fromList((await pair.extractPublicKey()).bytes);
}

/// X25519 shared secret.
Future<Uint8List> refX25519(List<int> privateKey, List<int> peerPublic) async {
  final pair = await _x25519.newKeyPairFromSeed(privateKey);
  final shared = await _x25519.sharedSecretKey(
    keyPair: pair,
    remotePublicKey: ref.SimplePublicKey(
      peerPublic,
      type: ref.KeyPairType.x25519,
    ),
  );
  return Uint8List.fromList(await shared.extractBytes());
}

/// Ed25519 verify key for a 32-byte seed.
Future<Uint8List> refEd25519Public(List<int> seed) async {
  final pair = await _ed25519.newKeyPairFromSeed(seed);
  return Uint8List.fromList((await pair.extractPublicKey()).bytes);
}

/// Ed25519 signature (64 bytes, deterministic).
Future<Uint8List> refEd25519Sign(List<int> seed, List<int> message) async {
  final pair = await _ed25519.newKeyPairFromSeed(seed);
  final sig = await _ed25519.sign(message, keyPair: pair);
  return Uint8List.fromList(sig.bytes);
}

/// Ed25519 verification.
Future<bool> refEd25519Verify(
  List<int> publicKey,
  List<int> message,
  List<int> signature,
) {
  return _ed25519.verify(
    message,
    signature: ref.Signature(
      signature,
      publicKey: ref.SimplePublicKey(publicKey, type: ref.KeyPairType.ed25519),
    ),
  );
}

/// AES-256-GCM seal; returns `ciphertext || 16-byte tag`.
Future<Uint8List> refGcmSeal({
  required List<int> key,
  required List<int> nonce,
  required List<int> plaintext,
  List<int> aad = const [],
}) async {
  final box = await _aesGcm.encrypt(
    plaintext,
    secretKey: ref.SecretKey(key),
    nonce: nonce,
    aad: aad,
  );
  return cat([box.cipherText, box.mac.bytes]);
}

/// AES-256-GCM open of `ciphertext || 16-byte tag`; throws when the tag does
/// not verify.
Future<Uint8List> refGcmOpen({
  required List<int> key,
  required List<int> nonce,
  required List<int> ciphertextWithTag,
  List<int> aad = const [],
}) async {
  final n = ciphertextWithTag.length - 16;
  if (n < 0) throw const FormatException('ciphertext shorter than the tag');
  final plaintext = await _aesGcm.decrypt(
    ref.SecretBox(
      ciphertextWithTag.sublist(0, n),
      nonce: nonce,
      mac: ref.Mac(ciphertextWithTag.sublist(n)),
    ),
    secretKey: ref.SecretKey(key),
    aad: aad,
  );
  return Uint8List.fromList(plaintext);
}

/// One protocol-23 transport frame as the reference builds it:
/// `[4 length BE][12 nonce = 4 zero bytes + uint64 BE counter][ct + tag]`,
/// empty AAD.
Future<Uint8List> refTransportFrame({
  required List<int> key,
  required int counter,
  required List<int> plaintext,
}) async {
  final nonce = cat([Uint8List(4), u64(counter)]);
  final ct = await refGcmSeal(key: key, nonce: nonce, plaintext: plaintext);
  return cat([u32(nonce.length + ct.length), nonce, ct]);
}

/// The two protocol-23 transport keys:
/// `clientKey = HKDF(shared, salt = min(verifyKeys), "tcp-client")`,
/// `serverKey = HKDF(shared, salt = max(verifyKeys), "tcp-server")`
/// (unsigned lexicographic order). The client is the connection initiator.
({Uint8List clientKey, Uint8List serverKey}) refTransportKeys({
  required List<int> sharedSecret,
  required List<int> verifyKeyA,
  required List<int> verifyKeyB,
}) {
  var aIsMin = true;
  for (var i = 0; i < verifyKeyA.length; i++) {
    if (verifyKeyA[i] != verifyKeyB[i]) {
      aIsMin = verifyKeyA[i] < verifyKeyB[i];
      break;
    }
  }
  final minKey = aIsMin ? verifyKeyA : verifyKeyB;
  final maxKey = aIsMin ? verifyKeyB : verifyKeyA;
  return (
    clientKey: refHkdf(
      ikm: sharedSecret,
      salt: minKey,
      info: 'tcp-client',
      length: 32,
    ),
    serverKey: refHkdf(
      ikm: sharedSecret,
      salt: maxKey,
      info: 'tcp-server',
      length: 32,
    ),
  );
}
