import 'dart:convert';
import 'dart:typed_data';

import 'package:hex/hex.dart';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';

/// Thrown when a v5 group envelope carries an epoch this session has no keys
/// for (newer than the current epoch, or older than the archive). The caller
/// buffers the item and drains the buffer once the rotation arrives
/// (master spec MS08, Decision 10).
class GroupUnknownEpochException implements Exception {
  final int epoch;

  /// Set when the keys are here and the message is held back: the record
  /// whose keys they are.
  final String? heldUnder;

  GroupUnknownEpochException(this.epoch, {this.heldUnder});

  @override
  String toString() => 'GroupUnknownEpochException: epoch $epoch';
}

/// Thrown when a group envelope cannot be decrypted for a non-epoch reason:
/// unknown sender, bad signature, replayed counter or a skip gap beyond the
/// bounds. The item is dropped (re-sending it can never succeed).
class GroupCryptoException implements Exception {
  final String message;
  GroupCryptoException(this.message);

  @override
  String toString() => 'GroupCryptoException: $message';
}

/// The result of decrypting a v5 group envelope: the inner plaintext plus
/// the authenticated sender.
class GroupDecryptResult {
  final Uint8List plaintext;

  /// Sender member id (hex) — verified via the envelope's Ed25519 signature
  /// (the member id is the verify key, Decision 4).
  final String senderMemberIdHex;

  /// The key epoch the message was encrypted under.
  final int epoch;

  /// The record whose keys opened the message.
  final String recordId;

  /// The sender's message counter within [epoch].
  final int counter;

  const GroupDecryptResult({
    required this.plaintext,
    required this.senderMemberIdHex,
    required this.epoch,
    required this.recordId,
    required this.counter,
  });
}

/// MS08 group crypto session: epoch sender keys (master spec MS08,
/// Decisions 3–6).
///
/// Per epoch `e`, all members derive from one admin-distributed 32-byte
/// `group_secret_e`:
///
/// ```
/// ck_0(M)   = HKDF(ikm = secret_e, salt = member_id_M (hex-decoded),
///                  info = "ms08-chain-v1", L = KDF hash length (32))
/// K_out(e)  = HKDF(ikm = secret_e, salt = empty, info = "ms08-outer-v1",
///                  L = E2E AEAD key length (32))
/// MK_N      = HKDF(ikm = ck_N, salt = empty, info = "ms08-msg-v1",
///                  L = E2E AEAD key length (32))
/// ck_{N+1}  = HKDF(ikm = ck_N, salt = empty, info = "ms08-adv-v1",
///                  L = KDF hash length (32))
/// ```
///
/// HKDF is the KDF of the E2E suite (HKDF-SHA-256); the info strings are
/// Latin-1 bytes.
///
/// The secret itself is **not stored** — [installEpoch] derives every
/// member's chain seed plus the outer key and lets the secret go out of
/// scope, so hash-chain forward secrecy holds from installation onward
/// (used message keys and chain keys are dropped as the chains advance).
///
/// Envelope v5 (group message):
///
/// ```
/// outer: [0x05][key_epoch 4 BE][nonce 12][ct+tag]     // K_out, AAD = utf8(group_id)
/// inner: [member_id 32][N 4 BE][nonce 12][ct+tag][sig 64]
///        inner AAD = utf8(group_id) ‖ epoch ‖ member_id ‖ N
///        sig = Ed25519(member) over AAD ‖ nonce ‖ ct
/// ```
///
/// The outer layer hides the sender pseudonym and counter from the OH host
/// (metadata matrix, Decision 5); the inner signature provides sender
/// authenticity — an attacker (or another member) cannot forge messages for
/// a member id they do not hold the signing seed of, and an unknown member
/// id has no derived chain, so membership is enforced implicitly.
///
/// Envelope v6 (sealed control, Decision 6) is stateless and lives in the
/// static [seal]/[unseal] pair.
///
/// Keys belong to a record (one change of the group). One record is current;
/// the others are kept for reading, and several of them may carry the same
/// epoch. Keys of a record still waiting to become valid are held apart and
/// open nothing (see [setWaiting]). A record installed by [installEpoch] is named `base:<epoch>`.
///
/// Out-of-order delivery uses a bounded skipped-key store per sender chain
/// (bounds mirror the 1:1 ratchet, Decision 11); kept keys serve late
/// arrivals and expire after [epochLifetime].
class GroupCryptoSession {
  /// Version bytes, continuing the v3/v4 envelope numbering.
  static const int versionGroupMessage = 0x05;
  static const int versionSealedControl = 0x06;

  static const String _infoChain = 'ms08-chain-v1';
  static const String _infoOuter = 'ms08-outer-v1';
  static const String _infoMessageKey = 'ms08-msg-v1';
  static const String _infoChainStep = 'ms08-adv-v1';
  static const String _infoSealed = 'ms08-sealed-v1';

  /// Maximum chain advance per incoming message (Decision 11).
  static const int maxSkip = 512;

  /// Maximum retained skipped keys across all chains of the group.
  static const int maxSkippedKeys = 2048;

  /// Retention for skipped keys and archived epochs (Decision 11).
  static const Duration epochLifetime = Duration(days: 30);

  /// Fixed envelope overhead: outer (1 + 4 + 12 + 16) + inner
  /// (32 + 4 + 12 + 16 + 64) = 161 bytes (master spec MS08, Decision 5).
  static int get envelopeOverhead {
    final aead = crypto.e2e.aead;
    final outer = 1 + 4 + aead.nonceLength + aead.tagLength;
    final inner =
        _memberIdLength +
        4 +
        aead.nonceLength +
        aead.tagLength +
        crypto.signatures.signatureLength;
    return outer + inner;
  }

  /// A member id is the member's signature public key (Decision 4).
  static int get _memberIdLength => crypto.signatures.publicKeyLength;

  /// Length of a group secret (32): the one source of truth for whoever
  /// draws one (`rotateGroupKey`) and for the check in [installEpoch]. The
  /// secret only ever feeds the KDF as input key material, so it is as long
  /// as the KDF's hash.
  static int get secretLength => crypto.e2e.kdf.hashLength;

  /// Length of a chain key: like the group secret it only feeds the KDF.
  static int get _chainKeyLength => crypto.e2e.kdf.hashLength;

  final String groupId;
  int _epoch;
  Uint8List? _outerKey;

  /// Record of the current keys; null while there are none.
  String? _recordId;

  /// Live sender chains by member id (hex). Only members present at the
  /// epoch install have a chain — the implicit membership check.
  final Map<String, _SenderChain> _chains;

  /// Keys of records that are not current, by record id.
  final Map<String, _KeptKeys> _kept;

  /// Serializes encrypt/decrypt so concurrent calls cannot interleave
  /// their chain steps (mirrors `RatchetSession`).
  Future<void> _pending = Future.value();

  GroupCryptoSession._({
    required this.groupId,
    required this._epoch,
    required this._outerKey,
    required this._recordId,
    required this._chains,
    required this._kept,
  });

  /// A fresh session with no epoch installed yet (epoch 0) — the state of a
  /// joiner waiting for its first rotation.
  factory GroupCryptoSession.empty(String groupId) {
    return GroupCryptoSession._(
      groupId: groupId,
      epoch: 0,
      outerKey: null,
      recordId: null,
      chains: {},
      kept: {},
    );
  }

  /// The current key epoch (0 = none installed).
  int get epoch => _epoch;

  /// True once an epoch is installed and messages can be sent/received.
  bool get hasEpoch => _epoch > 0 && _outerKey != null;

  /// Record of the current keys; null while there are none.
  String? get recordId => _recordId;

  /// Whether the keys of [id] are here.
  bool holds(String id) => id == _recordId || _kept.containsKey(id);

  /// Installs epoch [newEpoch] from its 32-byte [secret]: derives the outer
  /// key and one chain seed per member in [memberIdsHex], keeps the previous
  /// keys and lets the secret go out of scope (Decision 3).
  ///
  /// Rotations may arrive out of order; an epoch at or below the current one
  /// is ignored (returns false). Returns true when the epoch was installed.
  Future<bool> installEpoch(
    int newEpoch,
    List<int> secret,
    List<String> memberIdsHex,
  ) {
    return _synchronized(() async {
      _checkSecret(secret);
      final recordId = _baseId(newEpoch);
      // Never derive anew over keys whose chains may have advanced.
      if (newEpoch <= _epoch || _kept.containsKey(recordId)) return false;
      final keys = await _derive(newEpoch, secret, memberIdsHex);
      _makeCurrent(recordId, keys);
      return true;
    });
  }

  /// Derives and keeps the keys of the record [recordId] without making it
  /// current. Returns the id under which they are held: another one if a record
  /// has the same keys already (a change delivered again after an update from
  /// `base:<epoch>`), since a second set would start its counters anew. Known
  /// keys stay as they are; dropped ones must never be added again. Keys of a
  /// [waiting] record stand in the way of none.
  Future<String> addKeys(
    String recordId,
    int epoch,
    List<int> secret,
    List<String> memberIdsHex, {
    bool waiting = false,
  }) {
    return _synchronized(() async {
      _checkSecret(secret);
      if (recordId == _recordId || _kept.containsKey(recordId)) return recordId;
      final keys = await _derive(epoch, secret, memberIdsHex);
      final outer = HEX.encode(keys.outerKey);
      bool same(int otherEpoch, Uint8List? other) =>
          otherEpoch == epoch && other != null && HEX.encode(other) == outer;
      if (same(_epoch, _outerKey)) return _recordId!;
      for (final MapEntry(key: id, value: held) in _kept.entries) {
        if (!held.waiting && same(held.epoch, held.outerKey)) return id;
      }
      keys.waiting = waiting;
      _kept[recordId] = keys;
      _pruneKept();
      return recordId;
    });
  }

  /// Makes the keys of [recordId] current; the current ones are kept, with
  /// their chains. Returns false if the record has no keys here.
  Future<bool> switchTo(String recordId) {
    return _synchronized(() async {
      if (recordId == _recordId) return true;
      final keys = _kept.remove(recordId);
      if (keys == null) return false;
      _makeCurrent(recordId, keys);
      return true;
    });
  }

  /// Holds the keys of the records [waiting] apart and takes every other one
  /// into use. Returns those which would be a second set of keys in use: they
  /// stay apart, and their records are to go.
  Future<List<String>> setWaiting(Set<String> waiting) {
    return _synchronized(() async {
      final same = <String>[];
      for (final MapEntry(key: id, value: held) in _kept.entries) {
        if (waiting.contains(id)) {
          held.waiting = true;
          continue;
        }
        if (!held.waiting) continue;
        final outer = HEX.encode(held.outerKey);
        bool twin(int epoch, Uint8List? other) =>
            epoch == held.epoch && other != null && HEX.encode(other) == outer;
        if (twin(_epoch, _outerKey) ||
            _kept.values.any((k) => !k.waiting && twin(k.epoch, k.outerKey))) {
          same.add(id);
        } else {
          held.waiting = false;
        }
      }
      return same;
    });
  }

  /// Forgets the keys of the records [recordIds]. The current keys stay, so
  /// switch first.
  Future<void> dropKeys(Iterable<String> recordIds) {
    return _synchronized(() async {
      recordIds.forEach(_kept.remove);
    });
  }

  static String _baseId(int epoch) => 'base:$epoch';

  static void _checkSecret(List<int> secret) {
    if (secret.length != secretLength) {
      throw ArgumentError.value(
        secret.length,
        'secret',
        'group secret must be $secretLength bytes',
      );
    }
  }

  Future<_KeptKeys> _derive(
    int epoch,
    List<int> secret,
    List<String> memberIdsHex,
  ) async {
    final suite = crypto.e2e;
    final outerKey = await suite.kdf.derive(
      ikm: secret,
      salt: const [],
      info: latin1Bytes(_infoOuter),
      length: suite.aead.keyLength,
    );
    final chains = <String, _SenderChain>{};
    for (final memberIdHex in memberIdsHex) {
      final memberId = HEX.decode(memberIdHex);
      final seed = await suite.kdf.derive(
        ikm: secret,
        salt: memberId,
        info: latin1Bytes(_infoChain),
        length: _chainKeyLength,
      );
      chains[memberIdHex] = _SenderChain(chainKey: seed, next: 0);
    }
    return _KeptKeys(
      epoch: epoch,
      outerKey: outerKey,
      chains: chains,
      keptAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// [keys] must not be in [_kept] any more.
  void _makeCurrent(String recordId, _KeptKeys keys) {
    if (hasEpoch) {
      _kept[_recordId!] = _KeptKeys(
        epoch: _epoch,
        outerKey: _outerKey!,
        chains: Map.of(_chains),
        keptAtMs: DateTime.now().millisecondsSinceEpoch,
      );
    }
    _recordId = recordId;
    _epoch = keys.epoch;
    _outerKey = keys.outerKey;
    _chains
      ..clear()
      ..addAll(keys.chains);
    _pruneKept();
  }

  /// Encrypts [plaintext] into a v5 group envelope, advancing the own
  /// sender chain. The previous chain key and the message key are dropped.
  Future<Uint8List> encrypt(
    List<int> plaintext, {
    required String myMemberIdHex,
    required List<int> mySignSeed,
  }) {
    return _synchronized(() async {
      final outerKey = _outerKey;
      if (outerKey == null) {
        throw StateError('group $groupId has no epoch installed');
      }
      final chain = _chains[myMemberIdHex];
      if (chain == null) {
        throw StateError('own member id has no chain in epoch $_epoch');
      }

      final memberId = Uint8List.fromList(HEX.decode(myMemberIdHex));
      final counter = chain.next;
      final messageKey = await _messageKey(chain.chainKey);
      final aad = _innerAad(_epoch, memberId, counter);
      final aead = crypto.e2e.aead;
      final signer = crypto.signatures.signer;
      final innerNonce = crypto.random.bytes(aead.nonceLength);
      final innerCt = await aead.seal(messageKey, innerNonce, plaintext, aad);
      final signature = await signer.sign(
        signer.privateKeyFromBytes(mySignSeed),
        [...aad, ...innerNonce, ...innerCt],
      );

      final inner = BytesBuilder()
        ..add(memberId)
        ..add(_uint32be(counter))
        ..add(innerNonce)
        ..add(innerCt)
        ..add(signature);

      final outerNonce = crypto.random.bytes(aead.nonceLength);
      final outerCt = await aead.seal(
        outerKey,
        outerNonce,
        inner.toBytes(),
        utf8.encode(groupId),
      );

      // Commit the advance only after everything above succeeded.
      chain.chainKey = await _stepChain(chain.chainKey);
      chain.next = counter + 1;

      final out = BytesBuilder()
        ..addByte(versionGroupMessage)
        ..add(_uint32be(_epoch))
        ..add(outerNonce)
        ..add(outerCt);
      return out.toBytes();
    });
  }

  /// Verifies and decrypts a v5 group envelope, advancing the sender's
  /// chain (out-of-order messages are served from / recorded into the
  /// bounded skipped-key store).
  ///
  /// Every record of the message's epoch is tried, the current one first.
  ///
  /// Throws [GroupUnknownEpochException] when the epoch has no keys here, or
  /// when none of them opens the message and another record of that epoch may
  /// exist: there are several here, or the caller says so with
  /// [siblingPossible] (buffer the item). Throws [GroupCryptoException] for unknown senders, bad
  /// signatures, replays or oversized gaps, [AeadAuthenticationException]
  /// for tampered ciphertexts and [FormatException] for malformed input.
  /// Every throw leaves the session unchanged; a returned result has already
  /// advanced the chain (or dropped the used skipped key), whether or not
  /// its plaintext decodes afterwards.
  Future<GroupDecryptResult> decrypt(
    List<int> payload, {
    bool siblingPossible = false,
    bool Function(String recordId, String senderMemberIdHex)? held,
  }) {
    return _synchronized(() async {
      final aead = crypto.e2e.aead;
      final verifier = crypto.signatures.verifier;
      final signatureLength = crypto.signatures.signatureLength;
      final data = Uint8List.fromList(payload);
      if (data.length < 1 + 4 + aead.nonceLength) {
        throw const FormatException('group envelope: truncated header');
      }
      if (data[0] != versionGroupMessage) {
        throw FormatException('group envelope: bad version ${data[0]}');
      }
      final epoch = ByteData.sublistView(data, 1, 5).getUint32(0);
      final outerNonce = Uint8List.sublistView(data, 5, 5 + aead.nonceLength);
      final outerCt = Uint8List.sublistView(data, 5 + aead.nonceLength);

      final candidates = [
        if (epoch == _epoch && _outerKey != null)
          (_recordId!, _outerKey!, _chains),
        for (final entry in _kept.entries)
          if (entry.value.epoch == epoch && !entry.value.waiting)
            (entry.key, entry.value.outerKey, entry.value.chains),
      ];
      if (candidates.isEmpty) throw GroupUnknownEpochException(epoch);
      final apart = _kept.values.any((k) => k.waiting && k.epoch == epoch);

      late final Uint8List inner;
      late final String recordId;
      late final Map<String, _SenderChain> chains;
      for (var i = 0; ; i++) {
        final (id, outerKey, candidate) = candidates[i];
        try {
          inner = await aead.open(
            outerKey,
            outerNonce,
            outerCt,
            utf8.encode(groupId),
          );
          recordId = id;
          chains = candidate;
          break;
        } on AeadAuthenticationException {
          if (i + 1 < candidates.length) continue;
          if (siblingPossible || apart || candidates.length > 1) {
            throw GroupUnknownEpochException(epoch);
          }
          rethrow;
        }
      }

      // inner: [member_id 32][N 4][nonce 12][ct+tag >= 16][sig 64]
      final idLength = _memberIdLength;
      final headerLength = idLength + 4 + aead.nonceLength;
      if (inner.length < headerLength + aead.tagLength + signatureLength) {
        throw const FormatException('group envelope: truncated inner');
      }
      final memberId = Uint8List.sublistView(inner, 0, idLength);
      final counter = ByteData.sublistView(
        inner,
        idLength,
        idLength + 4,
      ).getUint32(0);
      final innerNonce = Uint8List.sublistView(
        inner,
        idLength + 4,
        headerLength,
      );
      final innerCt = Uint8List.sublistView(
        inner,
        headerLength,
        inner.length - signatureLength,
      );
      final signature = Uint8List.sublistView(
        inner,
        inner.length - signatureLength,
      );
      final memberIdHex = HEX.encode(memberId);

      final chain = chains[memberIdHex];
      if (chain == null) {
        throw GroupCryptoException(
          'no chain for sender $memberIdHex in epoch $epoch '
          '(not a member at that epoch)',
        );
      }

      // The member id is the verify key (Decision 4).
      final aad = _innerAad(epoch, memberId, counter);
      final signatureValid = await verifier.verify(
        verifier.publicKeyFromBytes(memberId),
        [...aad, ...innerNonce, ...innerCt],
        signature,
      );
      if (!signatureValid) {
        throw GroupCryptoException('invalid sender signature');
      }
      // Not used up: it can be read once [held] no longer says so.
      if (held?.call(recordId, memberIdHex) ?? false) {
        throw GroupUnknownEpochException(epoch, heldUnder: recordId);
      }

      // Serve a skipped counter from the store (single-use).
      final skippedIndex = chain.skipped.indexWhere(
        (s) => s.counter == counter,
      );
      if (skippedIndex >= 0) {
        final plaintext = await aead.open(
          chain.skipped[skippedIndex].messageKey,
          innerNonce,
          innerCt,
          aad,
        );
        chain.skipped.removeAt(skippedIndex);
        return GroupDecryptResult(
          plaintext: plaintext,
          senderMemberIdHex: memberIdHex,
          epoch: epoch,
          recordId: recordId,
          counter: counter,
        );
      }
      if (counter < chain.next) {
        throw GroupCryptoException(
          'no message key for counter $counter '
          '(chain already at ${chain.next} — replayed or expired message)',
        );
      }
      if (counter - chain.next > maxSkip) {
        throw GroupCryptoException(
          'gap of ${counter - chain.next} messages exceeds the maximum of '
          '$maxSkip skipped keys',
        );
      }

      // Advance on locals; commit only after the GCM tag verified.
      final newSkipped = <_SkippedKey>[];
      final now = DateTime.now().millisecondsSinceEpoch;
      var ck = chain.chainKey;
      for (var n = chain.next; n < counter; n++) {
        newSkipped.add(
          _SkippedKey(
            counter: n,
            messageKey: await _messageKey(ck),
            createdAtMs: now,
          ),
        );
        ck = await _stepChain(ck);
      }
      final messageKey = await _messageKey(ck);
      final plaintext = await aead.open(messageKey, innerNonce, innerCt, aad);

      chain.chainKey = await _stepChain(ck);
      chain.next = counter + 1;
      chain.skipped.addAll(newSkipped);
      _pruneSkipped();

      return GroupDecryptResult(
        plaintext: plaintext,
        senderMemberIdHex: memberIdHex,
        epoch: epoch,
        recordId: recordId,
        counter: counter,
      );
    });
  }

  // -----------------------------------------------------------------------
  // Sealed controls (envelope v6, Decision 6)
  // -----------------------------------------------------------------------

  /// Seals [plaintext] for the member holding [memberX25519Pub]:
  /// `[0x06][eph_pub 32][nonce 12][ct+tag]` with
  /// key = HKDF(X25519(eph, member), salt = eph_pub, "ms08-sealed-v1")
  /// and AAD = utf8(group id).
  static Future<Uint8List> seal(
    List<int> plaintext, {
    required List<int> memberX25519Pub,
    required String groupId,
  }) async {
    final suite = crypto.e2e;
    // The ephemeral key is drawn before the member key is looked at, so a
    // malformed member key fails after the draw, as it always did.
    final ephemeral = await suite.dh.generateKeyPair();
    final shared = await suite.dh.agree(
      ephemeral.privateKey,
      suite.dh.publicKeyFromBytes(memberX25519Pub),
    );
    final key = await suite.kdf.derive(
      ikm: shared,
      salt: ephemeral.publicKey.bytes,
      info: latin1Bytes(_infoSealed),
      length: suite.aead.keyLength,
    );
    final nonce = crypto.random.bytes(suite.aead.nonceLength);
    final ciphertext = await suite.aead.seal(
      key,
      nonce,
      plaintext,
      utf8.encode(groupId),
    );
    final out = BytesBuilder()
      ..addByte(versionSealedControl)
      ..add(ephemeral.publicKey.bytes)
      ..add(nonce)
      ..add(ciphertext);
    return out.toBytes();
  }

  /// Opens a sealed v6 control with the member's own X25519 private key.
  /// Throws [FormatException] on malformed input and
  /// [AeadAuthenticationException] when the box was not sealed for this key
  /// or group.
  static Future<Uint8List> unseal(
    List<int> payload, {
    required List<int> myX25519Priv,
    required String groupId,
  }) async {
    final suite = crypto.e2e;
    final ephemeralLength = suite.dh.publicKeyLength;
    final data = Uint8List.fromList(payload);
    final headerLength = 1 + ephemeralLength + suite.aead.nonceLength;
    if (data.length < headerLength + suite.aead.tagLength) {
      throw const FormatException('sealed control: truncated');
    }
    if (data[0] != versionSealedControl) {
      throw FormatException('sealed control: bad version ${data[0]}');
    }
    final ephPub = Uint8List.sublistView(data, 1, 1 + ephemeralLength);
    final nonce = Uint8List.sublistView(
      data,
      1 + ephemeralLength,
      headerLength,
    );
    final ciphertext = Uint8List.sublistView(data, headerLength);
    final shared = await suite.dh.agree(
      suite.dh.privateKeyFromBytes(myX25519Priv),
      suite.dh.publicKeyFromBytes(ephPub),
    );
    final key = await suite.kdf.derive(
      ikm: shared,
      salt: ephPub,
      info: latin1Bytes(_infoSealed),
      length: suite.aead.keyLength,
    );
    return suite.aead.open(key, nonce, ciphertext, utf8.encode(groupId));
  }

  // -----------------------------------------------------------------------
  // Persistence
  // -----------------------------------------------------------------------

  /// Serializes the session (chains, skipped keys, kept records) to JSON
  /// for on-device persistence. Treat the result as key material.
  ///
  /// A record named `base:<epoch>` is stored by its epoch alone, so a state
  /// of [installEpoch] only reads as it always did; any other record carries
  /// its id (`id` for the current one, the `archive` key plus `e` for a kept
  /// one).
  ///
  /// With [byEpoch] every record is named so, for a group where an epoch has
  /// one set of keys only.
  String toJson({bool byEpoch = false}) {
    bool plain(String id, int epoch) => byEpoch || id == _baseId(epoch);
    Map<String, dynamic> encodeChains(Map<String, _SenderChain> chains) => {
      for (final entry in chains.entries)
        entry.key: {
          'ck': HEX.encode(entry.value.chainKey),
          'n': entry.value.next,
          'skipped': [
            for (final s in entry.value.skipped)
              {
                'n': s.counter,
                'mk': HEX.encode(s.messageKey),
                'ts': s.createdAtMs,
              },
          ],
        },
    };
    return jsonEncode(<String, dynamic>{
      'v': 1,
      'epoch': _epoch,
      if (_recordId != null && !plain(_recordId!, _epoch)) 'id': _recordId,
      'ko': _outerKey != null ? HEX.encode(_outerKey!) : null,
      'chains': encodeChains(_chains),
      'archive': {
        for (final MapEntry(key: id, value: keys) in _kept.entries)
          (plain(id, keys.epoch) ? '${keys.epoch}' : id): {
            if (!plain(id, keys.epoch)) 'e': keys.epoch,
            'ko': HEX.encode(keys.outerKey),
            'chains': encodeChains(keys.chains),
            'ts': keys.keptAtMs,
            if (keys.waiting) 'w': true,
          },
      },
    });
  }

  /// Restores a session persisted with [toJson]. Throws [FormatException]
  /// on malformed input.
  factory GroupCryptoSession.fromJson(String groupId, String json) {
    try {
      final Object? decoded = jsonDecode(json);
      if (decoded is! Map<String, dynamic> || decoded['v'] != 1) {
        throw const FormatException('unsupported group crypto state');
      }
      Map<String, _SenderChain> decodeChains(Map<String, dynamic> raw) => {
        for (final entry in raw.entries)
          entry.key: _SenderChain(
            chainKey: Uint8List.fromList(
              HEX.decode((entry.value as Map<String, dynamic>)['ck'] as String),
            ),
            next: entry.value['n'] as int,
            skipped: [
              for (final s in entry.value['skipped'] as List)
                _SkippedKey(
                  counter: (s as Map<String, dynamic>)['n'] as int,
                  messageKey: Uint8List.fromList(HEX.decode(s['mk'] as String)),
                  createdAtMs: s['ts'] as int,
                ),
            ],
          ),
      };
      final epoch = decoded['epoch'] as int;
      final outerKey = decoded['ko'] != null
          ? Uint8List.fromList(HEX.decode(decoded['ko'] as String))
          : null;
      final kept = <String, _KeptKeys>{};
      for (final entry
          in (decoded['archive'] as Map<String, dynamic>).entries) {
        final raw = entry.value as Map<String, dynamic>;
        final named = raw['e'] as int?;
        final keptEpoch = named ?? int.parse(entry.key);
        kept[named != null ? entry.key : _baseId(keptEpoch)] = _KeptKeys(
          epoch: keptEpoch,
          outerKey: Uint8List.fromList(HEX.decode(raw['ko'] as String)),
          chains: decodeChains(raw['chains'] as Map<String, dynamic>),
          keptAtMs: raw['ts'] as int,
        )..waiting = raw['w'] == true;
      }
      return GroupCryptoSession._(
        groupId: groupId,
        epoch: epoch,
        outerKey: outerKey,
        recordId: outerKey == null
            ? null
            : decoded['id'] as String? ?? _baseId(epoch),
        chains: decodeChains(decoded['chains'] as Map<String, dynamic>),
        kept: kept,
      );
    } on FormatException {
      rethrow;
    } catch (e) {
      throw FormatException('malformed group crypto state: $e');
    }
  }

  // -----------------------------------------------------------------------
  // Internals
  // -----------------------------------------------------------------------

  Future<T> _synchronized<T>(Future<T> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.then((_) {}, onError: (_) {});
    return result;
  }

  Uint8List _innerAad(int epoch, Uint8List memberId, int counter) {
    final aad = BytesBuilder()
      ..add(utf8.encode(groupId))
      ..add(_uint32be(epoch))
      ..add(memberId)
      ..add(_uint32be(counter));
    return aad.toBytes();
  }

  static Future<Uint8List> _messageKey(Uint8List chainKey) {
    return crypto.e2e.kdf.derive(
      ikm: chainKey,
      salt: const [],
      info: latin1Bytes(_infoMessageKey),
      length: crypto.e2e.aead.keyLength,
    );
  }

  static Future<Uint8List> _stepChain(Uint8List chainKey) {
    return crypto.e2e.kdf.derive(
      ikm: chainKey,
      salt: const [],
      info: latin1Bytes(_infoChainStep),
      length: _chainKeyLength,
    );
  }

  void _pruneSkipped() {
    final cutoff =
        DateTime.now().millisecondsSinceEpoch - epochLifetime.inMilliseconds;
    var total = 0;
    for (final chain in _chains.values) {
      chain.skipped.removeWhere((s) => s.createdAtMs < cutoff);
      total += chain.skipped.length;
    }
    if (total > maxSkippedKeys) {
      // Evict oldest first across all chains.
      final all = <(_SenderChain, _SkippedKey)>[
        for (final chain in _chains.values)
          for (final s in chain.skipped) (chain, s),
      ]..sort((a, b) => a.$2.createdAtMs.compareTo(b.$2.createdAtMs));
      for (final (chain, key) in all.take(total - maxSkippedKeys)) {
        chain.skipped.remove(key);
      }
    }
  }

  void _pruneKept() {
    final cutoff =
        DateTime.now().millisecondsSinceEpoch - epochLifetime.inMilliseconds;
    _kept.removeWhere((_, keys) => keys.keptAtMs < cutoff);
  }

  static Uint8List _uint32be(int value) {
    final data = ByteData(4)..setUint32(0, value);
    return data.buffer.asUint8List();
  }
}

/// One sender's hash chain within an epoch.
class _SenderChain {
  Uint8List chainKey;
  int next;
  final List<_SkippedKey> skipped;

  _SenderChain({
    required this.chainKey,
    required this.next,
    List<_SkippedKey>? skipped,
  }) : skipped = skipped ?? [];
}

/// A message key retained for an out-of-order message.
class _SkippedKey {
  final int counter;
  final Uint8List messageKey;
  final int createdAtMs;

  const _SkippedKey({
    required this.counter,
    required this.messageKey,
    required this.createdAtMs,
  });
}

/// The keys of a record that is not current.
class _KeptKeys {
  final int epoch;
  final Uint8List outerKey;
  final Map<String, _SenderChain> chains;

  /// When they were derived or last stopped being current.
  final int keptAtMs;

  /// Of a record not valid (yet): not used to read.
  bool waiting = false;

  _KeptKeys({
    required this.epoch,
    required this.outerKey,
    required this.chains,
    required this.keptAtMs,
  });
}
