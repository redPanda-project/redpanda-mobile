import 'dart:convert';
import 'dart:typed_data';

import 'package:hex/hex.dart';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/pairing_words.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';

// Comparing words after pairing: three messages inside the channel ratchet.
//
//   1. scanner -> creator  commit = H(channel id, nJ)
//   2. creator -> scanner  nC
//   3. scanner -> creator  nJ
//
// Both then show words of H(binding, nC, nJ). Each side reveals its number
// only after everything the other side contributes is fixed, so a person in
// the middle gets one guess. That holds only while nothing revealed is
// forgotten: store a [PairingState] before sending what it allows.

/// Length of a number, of its commitment and of a binding.
const int _length = 32;

/// One pairing message: exactly one of the two fields, 32 bytes.
class PairingMessage {
  final Uint8List? commit;
  final Uint8List? nonce;

  const PairingMessage._(this.commit, this.nonce);

  /// Null when [commit] and [nonce] are not one valid message.
  static PairingMessage? of(List<int>? commit, List<int>? nonce) {
    if ((commit == null) == (nonce == null)) return null;
    if ((commit ?? nonce)!.length != _length) return null;
    return PairingMessage._(
      commit == null ? null : Uint8List.fromList(commit),
      nonce == null ? null : Uint8List.fromList(nonce),
    );
  }

  /// What to take from [message], decrypted from [payload] by [session]: null
  /// when it is to be dropped. A number sent in the opening chain is dropped;
  /// accepting one forgets that chain's keys.
  static Future<PairingMessage?> received(
    ChannelMessage message,
    RatchetSession session,
    List<int> payload,
  ) async {
    final pairing = of(message.pairingCommit, message.pairingNonce);
    if (pairing?.nonce == null) return pairing;
    if (session.isOpening(payload)) return null;
    await session.forgetOpeningKeys();
    return pairing;
  }
}

/// What both people see and compare.
class PairingResult {
  /// Four words.
  final List<String> words;

  /// 16 bytes which decide the colours and shape of the light.
  final Uint8List light;

  const PairingResult._(this.words, this.light);
}

/// The new state, and whether [PairingState.outgoing] of it is to be sent now.
typedef PairingStep = ({PairingState state, bool reply});

/// One side's state of the comparison of one channel. Immutable; every value
/// is set once and never replaced.
///
/// The binding is taken from the *stored* ratchet, through [observe] and
/// [receive]; everything else is computed from this state alone.
class PairingState {
  final String channelId;

  /// The side which showed the code.
  final bool isCreator;

  /// A conflict was seen: no words, nothing is sent, for good.
  final bool failed;

  final Uint8List? _own;
  final Uint8List? _commit;
  final Uint8List? _peer;
  final Uint8List? _binding;

  const PairingState._({
    required this.channelId,
    required this.isCreator,
    this.failed = false,
    this._own,
    this._commit,
    this._peer,
    this._binding,
  });

  /// The scanner's state; its number is drawn here.
  factory PairingState.joiner(String channelId) => PairingState._(
    channelId: channelId,
    isCreator: false,
    own: crypto.random.bytes(_length),
  );

  factory PairingState.creator(String channelId) =>
      PairingState._(channelId: channelId, isCreator: true);

  PairingState _with({
    Uint8List? own,
    Uint8List? commit,
    Uint8List? peer,
    Uint8List? binding,
    bool? failed,
  }) => PairingState._(
    channelId: channelId,
    isCreator: isCreator,
    failed: failed ?? this.failed,
    own: own ?? _own,
    commit: commit ?? _commit,
    peer: peer ?? _peer,
    binding: binding ?? _binding,
  );

  /// The comparison has failed for good.
  PairingState fail() => _with(failed: true);

  bool get _complete => _binding != null && _own != null && _peer != null;

  /// Whether [outgoing] is to be repeated from time to time.
  bool get unfinished =>
      !failed &&
      (isCreator
          ? _commit != null && _peer == null
          : _peer == null || _binding == null);

  /// The message this state allows to be sent, or null.
  PairingMessage? get outgoing {
    if (failed) return null;
    if (isCreator) {
      return _binding != null && _peer == null
          ? PairingMessage.of(null, _own)
          : null;
    }
    return _peer != null && _binding != null
        ? PairingMessage.of(null, _own)
        : PairingMessage.of(_commitment(_own!), null);
  }

  /// The words and the light, once both numbers are known.
  PairingResult? get result {
    if (failed || !_complete) return null;
    final digest = digestOf(
      _binding!,
      creatorNonce: isCreator ? _own! : _peer!,
      joinerNonce: isCreator ? _peer! : _own!,
    );
    // the first 44 bits, 11 for each word
    var bits = 0;
    for (var i = 0; i < 6; i++) {
      bits = bits << 8 | digest[i];
    }
    return PairingResult._([
      for (var shift = 37; shift >= 4; shift -= 11)
        pairingWords[bits >> shift & 0x7ff],
    ], Uint8List.fromList(digest.sublist(6, 22)));
  }

  /// The value words and light are read from.
  static Uint8List digestOf(
    List<int> binding, {
    required List<int> creatorNonce,
    required List<int> joinerNonce,
  }) => crypto.digest.hash([
    ...latin1Bytes('redpanda-pairing-words'),
    ...binding,
    ...creatorNonce,
    ...joinerNonce,
  ]);

  Uint8List _commitment(List<int> joinerNonce) => crypto.digest.hash([
    ...latin1Bytes('redpanda-pairing-commit'),
    ...utf8.encode(channelId),
    ...joinerNonce,
  ]);

  /// Takes account of [storedBinding], the binding of the ratchet state as it
  /// is stored now: adopts it once this state has something to reveal, and
  /// fails when it no longer is the one adopted.
  PairingStep observe(List<int>? storedBinding) {
    if (failed) return (state: this, reply: false);
    final binding = _binding;
    if (binding != null) {
      final same =
          storedBinding != null && constantTimeEquals(binding, storedBinding);
      return (state: same ? this : fail(), reply: false);
    }
    final ready = isCreator ? _commit != null : _peer != null;
    if (!ready || storedBinding == null || storedBinding.length != _length) {
      return (state: this, reply: false);
    }
    return (
      state: _with(binding: Uint8List.fromList(storedBinding)),
      reply: true,
    );
  }

  /// Applies a message of the contact.
  PairingStep receive(PairingMessage message, List<int>? storedBinding) {
    final observed = observe(storedBinding);
    final state = observed.state;
    if (state.failed) return (state: state, reply: false);
    final next = isCreator
        ? state._receiveAsCreator(message, storedBinding)
        : state._receiveAsJoiner(message, storedBinding);
    return (
      state: next.state,
      reply: !next.state.failed && (next.reply || observed.reply),
    );
  }

  PairingStep _receiveAsCreator(PairingMessage message, List<int>? stored) {
    final commit = message.commit;
    if (commit != null) {
      final known = _commit;
      if (known == null) {
        final next = _with(
          commit: commit,
          own: crypto.random.bytes(_length),
        ).observe(stored).state;
        return (state: next, reply: next._binding != null);
      }
      if (!constantTimeEquals(known, commit)) return _conflict();
      return (state: this, reply: _binding != null && _peer == null);
    }
    final nonce = message.nonce!;
    // Without a commitment, or before our own number could have been sent,
    // a number means nothing.
    if (_commit == null || _binding == null) return (state: this, reply: false);
    if (_peer != null) return (state: this, reply: false);
    if (!constantTimeEquals(_commit, _commitment(nonce))) {
      return (state: fail(), reply: false);
    }
    return (state: _with(peer: nonce), reply: false);
  }

  PairingStep _receiveAsJoiner(PairingMessage message, List<int>? stored) {
    // Only the creator takes commitments, so nothing can be mirrored back.
    final nonce = message.nonce;
    if (nonce == null) return (state: this, reply: false);
    final known = _peer;
    if (known == null) {
      final next = _with(peer: nonce).observe(stored).state;
      return (state: next, reply: next._binding != null);
    }
    if (!constantTimeEquals(known, nonce)) return _conflict();
    return (state: this, reply: _binding != null);
  }

  /// A second, different value. Once the words were there it changes nothing.
  PairingStep _conflict() => (state: _complete ? this : fail(), reply: false);

  String toJson() {
    String? hex(Uint8List? bytes) => bytes == null ? null : HEX.encode(bytes);
    return jsonEncode(<String, dynamic>{
      'v': 1,
      'channel': channelId,
      'creator': isCreator,
      'failed': failed,
      'own': hex(_own),
      'commit': hex(_commit),
      'peer': hex(_peer),
      'binding': hex(_binding),
    });
  }

  /// Restores a state written by [toJson]. Throws [FormatException] on
  /// anything else.
  factory PairingState.fromJson(String json) {
    const malformed = FormatException('malformed pairing state');
    final Object? map = jsonDecode(json);
    if (map is! Map<String, dynamic> || map['v'] != 1) throw malformed;
    final channel = map['channel'];
    final creator = map['creator'];
    final failed = map['failed'];
    if (channel is! String || creator is! bool || failed is! bool) {
      throw malformed;
    }
    Uint8List? bytes(String field) {
      final Object? hex = map[field];
      if (hex == null) return null;
      if (hex is! String || hex.length != 2 * _length) throw malformed;
      return Uint8List.fromList(HEX.decode(hex));
    }

    final state = PairingState._(
      channelId: channel,
      isCreator: creator,
      failed: failed,
      own: bytes('own'),
      commit: bytes('commit'),
      peer: bytes('peer'),
      binding: bytes('binding'),
    );
    final consistent = creator
        ? (state._commit == null) == (state._own == null) &&
              (state._peer == null && state._binding == null ||
                  state._commit != null)
        : state._own != null && state._commit == null;
    if (!consistent) throw malformed;
    return state;
  }
}
