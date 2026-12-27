import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../crypto/api/api.dart';
import '../../crypto/policy/policy.dart';
import 'record_key.dart';

/// The key schedule of one handshake (MS-CA spec §4.5). With `extract`,
/// `expand` and the hash `H` of the suite, `L` the hash length and `Z` L zero
/// bytes:
///
/// ```
/// E(secret, label, ctx, n) = expand(secret,
///     u16(n) ‖ u16(suite_id) ‖ u8(len(label)) ‖ label ‖ u8(len(ctx)) ‖ ctx, n)
/// early  = extract(Z, Z)
/// hs     = extract(E(early, "rp24 derived", H(""), L), kem_shared_secret)
/// master = extract(E(hs, "rp24 derived", H(""), L), Z)
/// handshake keys   E(hs, "rp24 s hs" | "rp24 c hs" [+ " iv"], TH(ServerHello), n)
/// finished keys    E(hs, "rp24 s fin" | "rp24 c fin", "", L)
/// traffic keys     E(master, "rp24 s ap" | "rp24 c ap" [+ " iv"], TH(Finished(C)), n)
/// finished MAC     extract(finished key, TH), which is HMAC
/// ```
///
/// [erase] overwrites the secrets of the schedule. The record keys handed out
/// belong to their holder, who erases them; the KEM shared secret stays the
/// caller's. Java: `im.redpanda.transport.v24.KeyScheduleV24`.
final class KeySchedule {
  final Kdf _kdf;
  final Aead _aead;
  final Uint8List _suiteTag;
  bool _trafficDerived = false;
  bool _erased = false;

  @visibleForTesting
  late final Uint8List early,
      derivedEarly,
      handshakeSecret,
      derivedHandshake,
      master,
      serverFinishedKey,
      clientFinishedKey;

  /// The traffic keys erased because [erase] came while they were derived.
  @visibleForTesting
  ({RecordKey server, RecordKey client})? droppedTraffic;

  /// The key the accepting side seals its handshake frames with.
  late final RecordKey serverHandshake;

  /// The key the dialer seals its handshake frames with.
  late final RecordKey clientHandshake;

  KeySchedule._(NegotiatedLink link)
    : _kdf = link.suite.kdf,
      _aead = link.suite.aead,
      _suiteTag = link.tag;

  /// [kemSecret] is the shared secret of the suite's KEM, [serverHelloHash]
  /// `TH(ServerHello)`; neither is changed until the future completes. Throws
  /// [ArgumentError] if one of them has the wrong length.
  static Future<KeySchedule> derive(
    NegotiatedLink link,
    List<int> kemSecret,
    List<int> serverHelloHash,
  ) async {
    if (kemSecret.length != link.suite.kem.sharedSecretLength) {
      throw ArgumentError('not a shared secret of the suite\'s KEM');
    }
    final schedule = KeySchedule._(link);
    await schedule._derive(kemSecret, serverHelloHash);
    return schedule;
  }

  Future<void> _derive(List<int> kemSecret, List<int> serverHelloHash) async {
    _requireHash(serverHelloHash);
    final length = _kdf.hashLength;
    final zeros = Uint8List(length);
    final emptyHash = await _kdf.hash(const []);
    early = await _kdf.extract(zeros, zeros);
    derivedEarly = await _expand(early, 'rp24 derived', emptyHash, length);
    handshakeSecret = await _kdf.extract(derivedEarly, kemSecret);
    derivedHandshake = await _expand(
      handshakeSecret,
      'rp24 derived',
      emptyHash,
      length,
    );
    master = await _kdf.extract(derivedHandshake, zeros);
    serverHandshake = await _recordKey(
      handshakeSecret,
      'rp24 s hs',
      serverHelloHash,
    );
    clientHandshake = await _recordKey(
      handshakeSecret,
      'rp24 c hs',
      serverHelloHash,
    );
    serverFinishedKey = await _expand(
      handshakeSecret,
      'rp24 s fin',
      const [],
      length,
    );
    clientFinishedKey = await _expand(
      handshakeSecret,
      'rp24 c fin',
      const [],
      length,
    );
  }

  Future<Uint8List> serverFinished(List<int> transcriptHash) =>
      _mac(serverFinishedKey, transcriptHash);

  Future<Uint8List> clientFinished(List<int> transcriptHash) =>
      _mac(clientFinishedKey, transcriptHash);

  /// Whether [mac] is the server's finished MAC, compared in constant time.
  Future<bool> verifyServerFinished(
    List<int> transcriptHash,
    List<int> mac,
  ) async => constantTimeEquals(await serverFinished(transcriptHash), mac);

  /// The traffic keys of both directions, once. [clientFinishedHash] is
  /// `TH(Finished(C))`.
  Future<({RecordKey server, RecordKey client})> traffic(
    List<int> clientFinishedHash,
  ) async {
    _requireSecrets();
    _requireHash(clientFinishedHash);
    if (_trafficDerived) throw StateError('traffic keys were derived already');
    _trafficDerived = true;
    final server = await _recordKey(master, 'rp24 s ap', clientFinishedHash);
    final client = await _recordKey(master, 'rp24 c ap', clientFinishedHash);
    // erase() in between leaves keys of an overwritten secret.
    if (_erased) {
      server.erase();
      client.erase();
      droppedTraffic = (server: server, client: client);
    }
    _requireSecrets();
    return (server: server, client: client);
  }

  /// Overwrites the secrets; no MAC and no further key comes out afterwards.
  void erase() {
    _erased = true;
    for (final secret in [
      early,
      derivedEarly,
      handshakeSecret,
      derivedHandshake,
      master,
      serverFinishedKey,
      clientFinishedKey,
    ]) {
      secret.fillRange(0, secret.length, 0);
    }
  }

  /// The `info` of one expand step.
  @visibleForTesting
  static Uint8List info(
    List<int> suiteTag,
    String label,
    List<int> context,
    int length,
  ) => Uint8List.fromList([
    length >> 8,
    length & 0xff,
    ...suiteTag,
    label.length,
    ...latin1Bytes(label),
    context.length,
    ...context,
  ]);

  Future<Uint8List> _expand(
    Uint8List secret,
    String label,
    List<int> context,
    int length,
  ) => _kdf.expand(secret, info(_suiteTag, label, context, length), length);

  Future<RecordKey> _recordKey(
    Uint8List secret,
    String label,
    List<int> context,
  ) async {
    final key = await _expand(secret, label, context, _aead.keyLength);
    final iv = await _expand(secret, '$label iv', context, _aead.nonceLength);
    final recordKey = RecordKey(_aead, key, iv, _suiteTag);
    key.fillRange(0, key.length, 0);
    iv.fillRange(0, iv.length, 0);
    return recordKey;
  }

  Future<Uint8List> _mac(
    Uint8List finishedKey,
    List<int> transcriptHash,
  ) async {
    _requireSecrets();
    _requireHash(transcriptHash);
    final mac = await _kdf.extract(finishedKey, transcriptHash);
    _requireSecrets();
    return mac;
  }

  void _requireHash(List<int> transcriptHash) {
    if (transcriptHash.length != _kdf.hashLength) {
      throw ArgumentError('not a transcript hash of the suite');
    }
  }

  void _requireSecrets() {
    if (_erased) {
      throw StateError('the secrets of this handshake are erased');
    }
  }
}
