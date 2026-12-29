/// The messages of `crypto.proto` that identity, policy and the handshake read
/// and write, as plain values. `parse` follows [WireReader]; `encode` writes the canonical
/// form: ascending field numbers, default values left out, repeated numbers
/// packed. It is byte-equal to the Java node's for the rule states 0 to 4 of
/// `crypto.proto`.
///
/// Numbers are the raw values of the wire. A `uint32` is in `0..2^32-1`, a
/// `uint64` has the bits of the Java `long`: negative from 2^63. Whether a
/// number is a valid id is judged later, with [algId], [suiteId] and
/// [signatureBlock], at its place in the order of the checks.
library;

import 'dart:typed_data';

import '../api/api.dart';
import 'wire_reader.dart';

part 'handshake_messages.dart';

Uint8List _copy(List<int> bytes) =>
    Uint8List.fromList(bytes).asUnmodifiableView();

/// `TypedKey`.
final class WireTypedKey {
  final int algId;
  final Uint8List key;

  WireTypedKey(this.algId, List<int> key) : key = _copy(key);

  WireTypedKey._(this.algId, this.key);

  static WireTypedKey _read(WireReader reader) {
    var algId = 0;
    var key = _empty;
    while (!reader.isAtEnd) {
      final tag = reader.tag();
      switch ((tag.field, tag.type)) {
        case (1, WireType.varint):
          algId = reader.uint32();
        case (2, WireType.lengthDelimited):
          key = reader.bytes().asUnmodifiableView();
        default:
          reader.skip(tag);
      }
    }
    return WireTypedKey._(algId, key);
  }

  /// The `TypedKey` message, one value of a `repeated TypedKey` field.
  Uint8List encode() =>
      (_Writer()
            ..number(1, algId)
            ..bytes(2, key))
          .take();

  /// Throws [MalformedCryptoMessageException].
  factory WireTypedKey.parse(List<int> input) =>
      _read(WireReader(Uint8List.fromList(input)));
}

/// `DhtRecord` of `commands.proto`.
final class WireDhtRecord {
  final int kind;
  final Uint8List location;
  final int timestampMs;
  final List<WireTypedKey> keys;
  final Uint8List content;
  final List<WireSignature> signature;

  WireDhtRecord({
    required this.kind,
    required List<int> location,
    required this.timestampMs,
    required List<WireTypedKey> keys,
    required List<int> content,
    required List<WireSignature> signature,
  }) : location = _copy(location),
       keys = List.unmodifiable(keys),
       content = _copy(content),
       signature = List.unmodifiable(signature);

  /// Throws [MalformedCryptoMessageException].
  factory WireDhtRecord.parse(List<int> input) {
    final reader = WireReader(Uint8List.fromList(input));
    var kind = 0;
    var location = _empty;
    var timestampMs = 0;
    final keys = <WireTypedKey>[];
    var content = _empty;
    final signature = <WireSignature>[];
    while (!reader.isAtEnd) {
      final tag = reader.tag();
      switch ((tag.field, tag.type)) {
        case (1, WireType.varint):
          kind = reader.uint32();
        case (2, WireType.lengthDelimited):
          location = reader.bytes();
        case (3, WireType.varint):
          timestampMs = reader.varint();
        case (4, WireType.lengthDelimited):
          keys.add(WireTypedKey._read(reader.message()));
        case (5, WireType.lengthDelimited):
          content = reader.bytes();
        case (6, WireType.lengthDelimited):
          _readSignatures(reader.message(), signature);
        default:
          reader.skip(tag);
      }
    }
    return WireDhtRecord(
      kind: kind,
      location: location,
      timestampMs: timestampMs,
      keys: keys,
      content: content,
      signature: signature,
    );
  }

  Uint8List encode() {
    final out = _Writer()
      ..number(1, kind)
      ..bytes(2, location)
      ..number(3, timestampMs);
    for (final key in keys) {
      out.entry(4, key.encode());
    }
    out
      ..bytes(5, content)
      ..entry(6, _encodeSignatures(signature));
    return out.take();
  }
}

/// [values] as entries of the length-delimited field [field] of a message, to
/// be merged into it.
Uint8List encodeFieldEntries(int field, List<List<int>> values) {
  final out = _Writer();
  for (final value in values) {
    out.entry(field, value);
  }
  return out.take();
}

/// `KeyBundle`.
final class WireKeyBundle {
  final Uint8List identityTlv;
  final Uint8List powNonce;
  final int seq;
  final int notAfter;
  final List<WireTypedKey> sigKeys;
  final List<WireTypedKey> kemKeys;
  final List<int> suites;

  WireKeyBundle({
    required List<int> identityTlv,
    required List<int> powNonce,
    required this.seq,
    required this.notAfter,
    required List<WireTypedKey> sigKeys,
    required List<WireTypedKey> kemKeys,
    required List<int> suites,
  }) : identityTlv = _copy(identityTlv),
       powNonce = _copy(powNonce),
       sigKeys = List.unmodifiable(sigKeys),
       kemKeys = List.unmodifiable(kemKeys),
       suites = List.unmodifiable(suites);

  WireKeyBundle._(
    this.identityTlv,
    this.powNonce,
    this.seq,
    this.notAfter,
    this.sigKeys,
    this.kemKeys,
    this.suites,
  );

  /// Throws [MalformedCryptoMessageException].
  factory WireKeyBundle.parse(List<int> input) {
    final reader = WireReader(Uint8List.fromList(input));
    var identityTlv = _empty;
    var powNonce = _empty;
    var seq = 0;
    var notAfter = 0;
    final sigKeys = <WireTypedKey>[];
    final kemKeys = <WireTypedKey>[];
    final suites = <int>[];
    while (!reader.isAtEnd) {
      final tag = reader.tag();
      switch ((tag.field, tag.type)) {
        case (1, WireType.lengthDelimited):
          identityTlv = reader.bytes().asUnmodifiableView();
        case (2, WireType.lengthDelimited):
          powNonce = reader.bytes().asUnmodifiableView();
        case (3, WireType.varint):
          seq = reader.varint();
        case (4, WireType.varint):
          notAfter = reader.varint();
        case (5, WireType.lengthDelimited):
          sigKeys.add(WireTypedKey._read(reader.message()));
        case (6, WireType.lengthDelimited):
          kemKeys.add(WireTypedKey._read(reader.message()));
        case (7, WireType.varint):
          suites.add(reader.uint32());
        case (7, WireType.lengthDelimited):
          _readPacked(reader, suites);
        default:
          reader.skip(tag);
      }
    }
    return WireKeyBundle._(
      identityTlv,
      powNonce,
      seq,
      notAfter,
      List.unmodifiable(sigKeys),
      List.unmodifiable(kemKeys),
      List.unmodifiable(suites),
    );
  }

  Uint8List encode() {
    final out = _Writer()
      ..bytes(1, identityTlv)
      ..bytes(2, powNonce)
      ..number(3, seq)
      ..number(4, notAfter);
    for (final key in sigKeys) {
      out.entry(5, key.encode());
    }
    for (final key in kemKeys) {
      out.entry(6, key.encode());
    }
    out.packed(7, suites);
    return out.take();
  }
}

/// `Signature`.
final class WireSignature {
  final int algId;
  final Uint8List sig;

  WireSignature(this.algId, List<int> sig) : sig = _copy(sig);

  WireSignature._(this.algId, this.sig);

  static WireSignature _read(WireReader reader) {
    var algId = 0;
    var sig = _empty;
    while (!reader.isAtEnd) {
      final tag = reader.tag();
      switch ((tag.field, tag.type)) {
        case (1, WireType.varint):
          algId = reader.uint32();
        case (2, WireType.lengthDelimited):
          sig = reader.bytes().asUnmodifiableView();
        default:
          reader.skip(tag);
      }
    }
    return WireSignature._(algId, sig);
  }

  Uint8List _encode() =>
      (_Writer()
            ..number(1, algId)
            ..bytes(2, sig))
          .take();
}

/// Adds the entries of one `SignatureBlock` message to [into].
void _readSignatures(WireReader reader, List<WireSignature> into) {
  while (!reader.isAtEnd) {
    final tag = reader.tag();
    switch ((tag.field, tag.type)) {
      case (1, WireType.lengthDelimited):
        into.add(WireSignature._read(reader.message()));
      default:
        reader.skip(tag);
    }
  }
}

Uint8List _encodeSignatures(List<WireSignature> signatures) {
  final out = _Writer();
  for (final signature in signatures) {
    out.entry(1, signature._encode());
  }
  return out.take();
}

/// `SignedKeyBundle`. Repeated `anchor_sigs` fields are one merged list.
final class WireSignedKeyBundle {
  final Uint8List bundle;
  final List<WireSignature> anchorSigs;

  WireSignedKeyBundle({
    required List<int> bundle,
    required List<WireSignature> anchorSigs,
  }) : bundle = _copy(bundle),
       anchorSigs = List.unmodifiable(anchorSigs);

  WireSignedKeyBundle._(this.bundle, this.anchorSigs);

  /// Throws [MalformedCryptoMessageException].
  factory WireSignedKeyBundle.parse(List<int> input) {
    final reader = WireReader(Uint8List.fromList(input));
    var bundle = _empty;
    final anchorSigs = <WireSignature>[];
    while (!reader.isAtEnd) {
      final tag = reader.tag();
      switch ((tag.field, tag.type)) {
        case (1, WireType.lengthDelimited):
          bundle = reader.bytes().asUnmodifiableView();
        case (2, WireType.lengthDelimited):
          _readSignatures(reader.message(), anchorSigs);
        default:
          reader.skip(tag);
      }
    }
    return WireSignedKeyBundle._(bundle, List.unmodifiable(anchorSigs));
  }

  /// `anchor_sigs` is written even if it is empty, as the node does.
  Uint8List encode() =>
      (_Writer()
            ..bytes(1, bundle)
            ..entry(2, _encodeSignatures(anchorSigs)))
          .take();
}

/// `SuiteRule`.
final class WireSuiteRule {
  final int suiteId;

  /// The last field 2 with wire type 0, its low 32 bits, known or not; null
  /// without such a field.
  final int? state;
  final int sunsetHint;

  WireSuiteRule({required this.suiteId, this.state, this.sunsetHint = 0});

  static WireSuiteRule _read(WireReader reader) {
    var suiteId = 0;
    int? state;
    var sunsetHint = 0;
    while (!reader.isAtEnd) {
      final tag = reader.tag();
      switch ((tag.field, tag.type)) {
        case (1, WireType.varint):
          suiteId = reader.uint32();
        case (2, WireType.varint):
          state = reader.uint32();
        case (3, WireType.varint):
          sunsetHint = reader.varint();
        default:
          reader.skip(tag);
      }
    }
    return WireSuiteRule(
      suiteId: suiteId,
      state: state,
      sunsetHint: sunsetHint,
    );
  }

  Uint8List _encode() =>
      (_Writer()
            ..number(1, suiteId)
            ..number(2, state ?? 0)
            ..number(3, sunsetHint))
          .take();
}

/// The `alg_ids` of one `SigSet` message.
List<int> _readSigSet(WireReader reader) {
  final algIds = <int>[];
  while (!reader.isAtEnd) {
    final tag = reader.tag();
    switch ((tag.field, tag.type)) {
      case (1, WireType.varint):
        algIds.add(reader.uint32());
      case (1, WireType.lengthDelimited):
        _readPacked(reader, algIds);
      default:
        reader.skip(tag);
    }
  }
  return List.unmodifiable(algIds);
}

/// `CryptoPolicy`.
final class WireCryptoPolicy {
  final int rootProfile;
  final int epoch;
  final int issuedAt;
  final List<WireSuiteRule> rules;

  /// The `alg_ids` of every `SigSet`.
  final List<List<int>> nodeSigSets;

  WireCryptoPolicy({
    required this.rootProfile,
    required this.epoch,
    required this.issuedAt,
    required List<WireSuiteRule> rules,
    required List<List<int>> nodeSigSets,
  }) : rules = List.unmodifiable(rules),
       nodeSigSets = List.unmodifiable([
         for (final set in nodeSigSets) List<int>.unmodifiable(set),
       ]);

  /// Throws [MalformedCryptoMessageException].
  factory WireCryptoPolicy.parse(List<int> input) {
    final reader = WireReader(Uint8List.fromList(input));
    var rootProfile = 0;
    var epoch = 0;
    var issuedAt = 0;
    final rules = <WireSuiteRule>[];
    final nodeSigSets = <List<int>>[];
    while (!reader.isAtEnd) {
      final tag = reader.tag();
      switch ((tag.field, tag.type)) {
        case (1, WireType.varint):
          rootProfile = reader.uint32();
        case (2, WireType.varint):
          epoch = reader.varint();
        case (3, WireType.varint):
          issuedAt = reader.varint();
        case (4, WireType.lengthDelimited):
          rules.add(WireSuiteRule._read(reader.message()));
        case (5, WireType.lengthDelimited):
          nodeSigSets.add(_readSigSet(reader.message()));
        default:
          reader.skip(tag);
      }
    }
    return WireCryptoPolicy(
      rootProfile: rootProfile,
      epoch: epoch,
      issuedAt: issuedAt,
      rules: rules,
      nodeSigSets: nodeSigSets,
    );
  }

  Uint8List encode() {
    final out = _Writer()
      ..number(1, rootProfile)
      ..number(2, epoch)
      ..number(3, issuedAt);
    for (final rule in rules) {
      out.entry(4, rule._encode());
    }
    for (final set in nodeSigSets) {
      out.entry(5, (_Writer()..packed(1, set)).take());
    }
    return out.take();
  }
}

/// `SignedPolicy`.
final class WireSignedPolicy {
  final Uint8List policy;
  final List<WireSignature> rootSigs;

  WireSignedPolicy({
    required List<int> policy,
    required List<WireSignature> rootSigs,
  }) : policy = _copy(policy),
       rootSigs = List.unmodifiable(rootSigs);

  WireSignedPolicy._(this.policy, this.rootSigs);

  /// Throws [MalformedCryptoMessageException].
  factory WireSignedPolicy.parse(List<int> input) {
    final reader = WireReader(Uint8List.fromList(input));
    var policy = _empty;
    final rootSigs = <WireSignature>[];
    while (!reader.isAtEnd) {
      final tag = reader.tag();
      switch ((tag.field, tag.type)) {
        case (1, WireType.lengthDelimited):
          policy = reader.bytes().asUnmodifiableView();
        case (2, WireType.lengthDelimited):
          rootSigs.add(WireSignature._read(reader.message()));
        default:
          reader.skip(tag);
      }
    }
    return WireSignedPolicy._(policy, List.unmodifiable(rootSigs));
  }

  Uint8List encode() {
    final out = _Writer()..bytes(1, policy);
    for (final signature in rootSigs) {
      out.entry(2, signature._encode());
    }
    return out.take();
  }
}

/// The algorithm id of a wire number; above `0xFFFF` it is
/// [MalformedCryptoMessageException].
AlgId algId(int wire) => AlgId.fromWire(_u16(wire));

/// The suite id of a wire number, as [algId].
SuiteId suiteId(int wire) => SuiteId.fromWire(_u16(wire));

int algIdValue(AlgId id) => _value(id.toBytes());

int suiteIdValue(SuiteId id) => _value(id.toBytes());

/// The block of a `repeated Signature` field: ids at most `0xFFFF` and strictly
/// ascending, else [MalformedCryptoMessageException].
SignatureBlock signatureBlock(List<WireSignature> signatures) {
  final entries = [
    for (final signature in signatures)
      SignatureBlockEntry(algId(signature.algId), signature.sig),
  ];
  try {
    return SignatureBlock(entries);
  } on FormatException catch (e) {
    throw MalformedCryptoMessageException(e.message);
  }
}

/// The entries of [block] as the values of a `repeated Signature` field.
List<WireSignature> wireSignatures(SignatureBlock block) => [
  for (final entry in block.entries)
    WireSignature(algIdValue(entry.alg), entry.signature),
];

/// The block of an encoded `SignatureBlock` message; unknown fields are
/// skipped. Throws [MalformedCryptoMessageException].
SignatureBlock parseSignatureBlock(List<int> input) {
  final signatures = <WireSignature>[];
  _readSignatures(WireReader(Uint8List.fromList(input)), signatures);
  return signatureBlock(signatures);
}

/// The `SignatureBlock` message of [block].
Uint8List encodeSignatureBlock(SignatureBlock block) =>
    _encodeSignatures(wireSignatures(block));

final Uint8List _empty = Uint8List(0).asUnmodifiableView();

int _u16(int wire) {
  if (wire < 0 || wire > 0xFFFF) {
    throw MalformedCryptoMessageException('$wire is no u16 id');
  }
  return wire;
}

int _value(Uint8List id) => (id[0] << 8) | id[1];

void _readPacked(WireReader reader, List<int> into) {
  final packed = WireReader(reader.bytes());
  while (!packed.isAtEnd) {
    into.add(packed.uint32());
  }
}

/// The canonical encoding of one message.
final class _Writer {
  final BytesBuilder _out = BytesBuilder();

  /// A singular number; 0 is left out.
  void number(int field, int value) {
    if (value == 0) return;
    _varint(field << 3 | WireType.varint);
    _varint(value);
  }

  /// A singular byte string; an empty one is left out.
  void bytes(int field, List<int> value) {
    if (value.isNotEmpty) entry(field, value);
  }

  /// A repeated entry or a message field, also when empty.
  void entry(int field, List<int> value) {
    _varint(field << 3 | WireType.lengthDelimited);
    _varint(value.length);
    _out.add(value);
  }

  void packed(int field, List<int> values) {
    if (values.isEmpty) return;
    final packed = _Writer();
    values.forEach(packed._varint);
    entry(field, packed.take());
  }

  Uint8List take() => _out.takeBytes();

  void _varint(int value) {
    var rest = value;
    while (rest & ~0x7f != 0) {
      _out.addByte(rest & 0x7f | 0x80);
      rest >>>= 7;
    }
    _out.addByte(rest);
  }
}
