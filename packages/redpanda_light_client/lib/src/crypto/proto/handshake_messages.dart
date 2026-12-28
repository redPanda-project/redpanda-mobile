/// The handshake messages of `crypto.proto` and the two policy messages that
/// follow it, read and written like the others: `parse` follows [WireReader]
/// and throws [MalformedCryptoMessageException], `encode` writes the canonical
/// form. Form only: which values are allowed is for the protocol to judge.
part of 'messages.dart';

/// `ClientHello`.
final class WireClientHello {
  final int clientType;
  final List<int> suites;
  final int policyEpoch;
  final Uint8List nonce;
  final int shareSuite;
  final Uint8List kemPublic;
  final int listenPort;

  WireClientHello({
    required this.clientType,
    required List<int> suites,
    required this.policyEpoch,
    required List<int> nonce,
    required this.shareSuite,
    required List<int> kemPublic,
    this.listenPort = 0,
  }) : suites = List.unmodifiable(suites),
       nonce = _copy(nonce),
       kemPublic = _copy(kemPublic);

  factory WireClientHello.parse(List<int> input) {
    var clientType = 0;
    final suites = <int>[];
    var policyEpoch = 0;
    var nonce = _empty;
    var shareSuite = 0;
    var kemPublic = _empty;
    var listenPort = 0;
    _scan(input, (reader, tag) {
      switch ((tag.field, tag.type)) {
        case (1, WireType.varint):
          clientType = reader.uint32();
        case (2, WireType.varint):
          suites.add(reader.uint32());
        case (2, WireType.lengthDelimited):
          _readPacked(reader, suites);
        case (3, WireType.varint):
          policyEpoch = reader.varint();
        case (4, WireType.lengthDelimited):
          nonce = reader.bytes();
        case (5, WireType.varint):
          shareSuite = reader.uint32();
        case (6, WireType.lengthDelimited):
          kemPublic = reader.bytes();
        case (7, WireType.varint):
          listenPort = reader.uint32();
        default:
          reader.skip(tag);
      }
    });
    return WireClientHello(
      clientType: clientType,
      suites: suites,
      policyEpoch: policyEpoch,
      nonce: nonce,
      shareSuite: shareSuite,
      kemPublic: kemPublic,
      listenPort: listenPort,
    );
  }

  Uint8List encode() =>
      (_Writer()
            ..number(1, clientType)
            ..packed(2, suites)
            ..number(3, policyEpoch)
            ..bytes(4, nonce)
            ..number(5, shareSuite)
            ..bytes(6, kemPublic)
            ..number(7, listenPort))
          .take();
}

/// `ServerHello`.
final class WireServerHello {
  final int selectedSuite;
  final List<int> suites;
  final int policyEpoch;
  final Uint8List nonce;
  final Uint8List kemCiphertext;
  final bool retry;

  WireServerHello({
    required this.selectedSuite,
    required List<int> suites,
    required this.policyEpoch,
    required List<int> nonce,
    List<int> kemCiphertext = const [],
    this.retry = false,
  }) : suites = List.unmodifiable(suites),
       nonce = _copy(nonce),
       kemCiphertext = _copy(kemCiphertext);

  factory WireServerHello.parse(List<int> input) {
    var selectedSuite = 0;
    final suites = <int>[];
    var policyEpoch = 0;
    var nonce = _empty;
    var kemCiphertext = _empty;
    var retry = false;
    _scan(input, (reader, tag) {
      switch ((tag.field, tag.type)) {
        case (1, WireType.varint):
          selectedSuite = reader.uint32();
        case (2, WireType.varint):
          suites.add(reader.uint32());
        case (2, WireType.lengthDelimited):
          _readPacked(reader, suites);
        case (3, WireType.varint):
          policyEpoch = reader.varint();
        case (4, WireType.lengthDelimited):
          nonce = reader.bytes();
        case (5, WireType.lengthDelimited):
          kemCiphertext = reader.bytes();
        case (6, WireType.varint):
          retry = reader.varint() != 0;
        default:
          reader.skip(tag);
      }
    });
    return WireServerHello(
      selectedSuite: selectedSuite,
      suites: suites,
      policyEpoch: policyEpoch,
      nonce: nonce,
      kemCiphertext: kemCiphertext,
      retry: retry,
    );
  }

  Uint8List encode() =>
      (_Writer()
            ..number(1, selectedSuite)
            ..packed(2, suites)
            ..number(3, policyEpoch)
            ..bytes(4, nonce)
            ..bytes(5, kemCiphertext)
            ..number(6, retry ? 1 : 0))
          .take();
}

/// `PolicyOffer`.
final class WirePolicyOffer {
  final Uint8List signedPolicy;

  WirePolicyOffer(List<int> signedPolicy) : signedPolicy = _copy(signedPolicy);

  factory WirePolicyOffer.parse(List<int> input) =>
      WirePolicyOffer(_onlyBytes(input));

  Uint8List encode() => (_Writer()..bytes(1, signedPolicy)).take();
}

/// `Alert`.
final class WireAlert {
  final int code;
  final Uint8List signedPolicy;

  WireAlert(this.code, List<int> signedPolicy)
    : signedPolicy = _copy(signedPolicy);

  factory WireAlert.parse(List<int> input) {
    var code = 0;
    var signedPolicy = _empty;
    _scan(input, (reader, tag) {
      switch ((tag.field, tag.type)) {
        case (1, WireType.varint):
          code = reader.uint32();
        case (2, WireType.lengthDelimited):
          signedPolicy = reader.bytes();
        default:
          reader.skip(tag);
      }
    });
    return WireAlert(code, signedPolicy);
  }

  Uint8List encode() =>
      (_Writer()
            ..number(1, code)
            ..bytes(2, signedPolicy))
          .take();
}

/// `Identity`.
final class WireIdentity {
  final Uint8List signedKeyBundle;
  final Uint8List keyBundleRef;

  WireIdentity({
    List<int> signedKeyBundle = const [],
    List<int> keyBundleRef = const [],
  }) : signedKeyBundle = _copy(signedKeyBundle),
       keyBundleRef = _copy(keyBundleRef);

  factory WireIdentity.parse(List<int> input) {
    var signedKeyBundle = _empty;
    var keyBundleRef = _empty;
    _scan(input, (reader, tag) {
      switch ((tag.field, tag.type)) {
        case (1, WireType.lengthDelimited):
          signedKeyBundle = reader.bytes();
        case (2, WireType.lengthDelimited):
          keyBundleRef = reader.bytes();
        default:
          reader.skip(tag);
      }
    });
    return WireIdentity(
      signedKeyBundle: signedKeyBundle,
      keyBundleRef: keyBundleRef,
    );
  }

  Uint8List encode() =>
      (_Writer()
            ..bytes(1, signedKeyBundle)
            ..bytes(2, keyBundleRef))
          .take();
}

/// `Verify`. Repeated `transcript_sig` fields are one merged list.
final class WireVerify {
  final List<WireSignature> transcriptSig;

  WireVerify(List<WireSignature> transcriptSig)
    : transcriptSig = List.unmodifiable(transcriptSig);

  factory WireVerify.parse(List<int> input) {
    final transcriptSig = <WireSignature>[];
    _scan(input, (reader, tag) {
      switch ((tag.field, tag.type)) {
        case (1, WireType.lengthDelimited):
          _readSignatures(reader.message(), transcriptSig);
        default:
          reader.skip(tag);
      }
    });
    return WireVerify(transcriptSig);
  }

  /// `transcript_sig` is written even if it is empty, as the node does.
  Uint8List encode() =>
      (_Writer()..entry(1, _encodeSignatures(transcriptSig))).take();
}

/// `Finished`.
final class WireFinished {
  final Uint8List mac;

  WireFinished(List<int> mac) : mac = _copy(mac);

  factory WireFinished.parse(List<int> input) =>
      WireFinished(_onlyBytes(input));

  Uint8List encode() => (_Writer()..bytes(1, mac)).take();
}

/// `PolicyAnnounce`.
final class WirePolicyAnnounce {
  final int epoch;

  WirePolicyAnnounce(this.epoch);

  factory WirePolicyAnnounce.parse(List<int> input) {
    var epoch = 0;
    _scan(input, (reader, tag) {
      switch ((tag.field, tag.type)) {
        case (1, WireType.varint):
          epoch = reader.varint();
        default:
          reader.skip(tag);
      }
    });
    return WirePolicyAnnounce(epoch);
  }

  Uint8List encode() => (_Writer()..number(1, epoch)).take();
}

/// `PolicyAnswer`.
final class WirePolicyAnswer {
  final Uint8List signedPolicy;

  WirePolicyAnswer(List<int> signedPolicy) : signedPolicy = _copy(signedPolicy);

  factory WirePolicyAnswer.parse(List<int> input) =>
      WirePolicyAnswer(_onlyBytes(input));

  Uint8List encode() => (_Writer()..bytes(1, signedPolicy)).take();
}

/// `KeyBundleRequest`.
final class WireKeyBundleRequest {
  final Uint8List fingerprint;

  WireKeyBundleRequest(List<int> fingerprint)
    : fingerprint = _copy(fingerprint);

  factory WireKeyBundleRequest.parse(List<int> input) =>
      WireKeyBundleRequest(_onlyBytes(input));

  Uint8List encode() => (_Writer()..bytes(1, fingerprint)).take();
}

/// `KeyBundleAnswer`.
final class WireKeyBundleAnswer {
  final Uint8List fingerprint;
  final Uint8List signedKeyBundle;

  WireKeyBundleAnswer({
    List<int> fingerprint = const [],
    List<int> signedKeyBundle = const [],
  }) : fingerprint = _copy(fingerprint),
       signedKeyBundle = _copy(signedKeyBundle);

  factory WireKeyBundleAnswer.parse(List<int> input) {
    var fingerprint = _empty;
    var signedKeyBundle = _empty;
    _scan(input, (reader, tag) {
      switch ((tag.field, tag.type)) {
        case (1, WireType.lengthDelimited):
          fingerprint = reader.bytes();
        case (2, WireType.lengthDelimited):
          signedKeyBundle = reader.bytes();
        default:
          reader.skip(tag);
      }
    });
    return WireKeyBundleAnswer(
      fingerprint: fingerprint,
      signedKeyBundle: signedKeyBundle,
    );
  }

  Uint8List encode() =>
      (_Writer()
            ..bytes(1, fingerprint)
            ..bytes(2, signedKeyBundle))
          .take();
}

/// Hands every field of [input] to [field], which reads or skips its value.
void _scan(
  List<int> input,
  void Function(WireReader reader, ({int field, int type}) tag) field,
) {
  final reader = WireReader(Uint8List.fromList(input));
  while (!reader.isAtEnd) {
    field(reader, reader.tag());
  }
}

/// Field 1 of a message that has no other one, a byte string.
Uint8List _onlyBytes(List<int> input) {
  var value = _empty;
  _scan(input, (reader, tag) {
    switch ((tag.field, tag.type)) {
      case (1, WireType.lengthDelimited):
        value = reader.bytes();
      default:
        reader.skip(tag);
    }
  });
  return value;
}
