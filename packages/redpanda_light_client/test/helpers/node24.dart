/// A small accepting node of protocol 24 for tests of the client without a
/// node process: it speaks with one dialing light client, bytes in, bytes out.
/// It is built from the client's own building blocks, so it proves nothing
/// about them; the vectors do. It checks what the client sends and throws on
/// anything else.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/network/v24/frame_reader.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:redpanda_light_client/src/network/v24/key_schedule.dart';
import 'package:redpanda_light_client/src/network/v24/record_key.dart';
import 'package:redpanda_light_client/src/network/v24/transcript.dart';

/// The clock at which the bundles of the vectors are valid.
const int node24Now = 1800000000;

/// Changes the body of a message of the node before it is sealed, and before it
/// enters the transcript.
typedef Tamper = Uint8List Function(int type, Uint8List body);

/// An identity of `key-bundle.json`.
final class Node24Identity {
  final Fingerprint fingerprint;
  final int seq;
  final Uint8List signedBundle;
  final Map<AlgId, PrivateKey> _keys;

  Node24Identity._(this.fingerprint, this.seq, this.signedBundle, this._keys);

  static Future<Node24Identity> load([int index = 0]) async {
    final file =
        jsonDecode(
              File(
                'test/crypto_core/vectors/redpandaj/key-bundle.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final bundle = (file['bundles'] as List)[index] as Map<String, dynamic>;
    final members = _registry
        .signatureSet(StandardSuites.signatureSetH)
        .members;
    final sigKeys = (bundle['sigKeys'] as List).cast<Map<String, dynamic>>();
    final keys = <AlgId, PrivateKey>{};
    for (var i = 0; i < members.length; i++) {
      final pair = await members[i].signer.deriveKeyPair(
        _unhex(sigKeys[i]['seed'] as String),
        '',
      );
      keys[members[i].id] = pair.privateKey;
    }
    return Node24Identity._(
      Fingerprint(_unhex(bundle['fingerprint'] as String)),
      int.parse('${bundle['seq']}'),
      _unhex(bundle['signedBundle'] as String),
      keys,
    );
  }
}

final SuiteRegistry _registry = SuiteRegistry.standard(
  StandardCryptoProvider(),
);

Uint8List _unhex(String text) => Uint8List.fromList([
  for (var i = 0; i < text.length; i += 2)
    int.parse(text.substring(i, i + 2), radix: 16),
]);

/// Every LINK suite over a KEM, so that the node can use whatever it names.
class _AllLinks implements PolicyView {
  @override
  List<SuiteId> acceptanceOrder(Layer layer) => _registry.shipped(Layer.link);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A traffic frame the node has opened.
typedef Node24Received = ({int type, Uint8List body});

final class Node24 {
  Node24(
    this.identity, {
    required this.epoch,
    required this.signedPolicy,
    this.suites = const [0x0111, 0x0112],
    this.tamper,
  });

  final Node24Identity identity;

  /// The node's policy: its epoch and bytes, and what it accepts, preferred
  /// first.
  final int epoch;
  final Uint8List signedPolicy;
  final List<int> suites;

  Tamper? tamper;

  /// While true, a PING is left for the test to answer.
  bool holdPong = false;

  /// Another `seq` in the ref than that of the bundle.
  int? refSeq;

  final FrameReader _reader = FrameReader();
  final Transcript _transcript = Transcript();
  final List<int> _out = [];

  WireClientHello? _hello;
  bool _retried = false;
  int _asked = 0;
  bool _alerted = false;
  late NegotiatedLink _link;
  KeySchedule? _schedule;
  ({RecordKey server, RecordKey client})? _traffic;

  /// The `SignedPolicy` of the client's `PolicyOffer`.
  Uint8List? offeredPolicy;

  /// Whether the client asked for the full bundle.
  bool bundleRequested = false;

  /// Whether the client's `Finished` was accepted.
  bool get done => _traffic != null;

  final List<Node24Received> received = [];

  /// Answers a traffic frame of the client at once, unless it returns null.
  Future<Node24Received?> Function(int type, Uint8List body)? responder;

  /// Takes bytes of the client and returns the node's answer.
  Future<Uint8List> receive(List<int> bytes) async {
    _reader.feed(bytes);
    while (true) {
      final frame = _reader.next(
        accepts: (_) => true,
        maxLength: (_) => 0x100000,
        minLength: (_) => 0,
      );
      if (frame == null) break;
      await _frame(frame);
    }
    return _take();
  }

  /// One traffic frame of the node.
  Future<Uint8List> send(int type, [List<int> body = const []]) =>
      _traffic!.server.seal(type, body);

  Uint8List _take() {
    final out = Uint8List.fromList(_out);
    _out.clear();
    return out;
  }

  Future<void> _frame(Frame frame) async {
    final traffic = _traffic;
    if (frame.type == HandshakeType.clientHello) {
      await _clientHello(frame.body);
    } else if (frame.type == HandshakeType.policyOffer) {
      _check(offeredPolicy == null && (_alerted || _schedule != null));
      offeredPolicy = WirePolicyOffer.parse(frame.body).signedPolicy;
    } else if (frame.type == HandshakeType.needBundle) {
      _check(!bundleRequested);
      bundleRequested = true;
      final body = await _schedule!.clientHandshake.open(
        frame.type,
        frame.body,
      );
      _check(body.isEmpty);
      await _sealed(
        HandshakeType.identity,
        WireIdentity(signedKeyBundle: identity.signedBundle).encode(),
        record: false,
      );
    } else if (frame.type == HandshakeType.finished && traffic == null) {
      final schedule = _schedule!;
      final body = await schedule.clientHandshake.open(frame.type, frame.body);
      final expected = await schedule.clientFinished(await _hash());
      _check(constantTimeEquals(WireFinished.parse(body).mac, expected));
      _transcript.append(frame.type, body);
      _traffic = await schedule.traffic(await _hash());
    } else {
      final body = await traffic!.client.open(frame.type, frame.body);
      received.add((type: frame.type, body: body));
      if (frame.type == Command24.ping.byte && !holdPong) {
        _out.addAll(await send(Command24.pong.byte));
      }
      final answer = await responder?.call(frame.type, body);
      if (answer != null) _out.addAll(await send(answer.type, answer.body));
    }
  }

  Future<void> _clientHello(Uint8List body) async {
    final hello = WireClientHello.parse(body);
    final first = _hello;
    _check(hello.clientType == 1 && hello.listenPort == 0);
    _check(first == null || _retried);
    _hello = hello;
    // after a retry, the suite asked for
    final selected = first == null
        ? suites.where(hello.suites.contains).firstOrNull
        : _asked;
    if (selected == null) {
      _alerted = true;
      _plaintext(HandshakeType.alert, WireAlert(1, signedPolicy).encode());
      return;
    }
    final retry = first == null && selected != hello.shareSuite;
    _asked = selected;
    _link = LinkNegotiator(_registry, _AllLinks()).select(selected)!;
    _transcript.append(HandshakeType.clientHello, body);
    if (retry) {
      _retried = true;
      await _transcript.retry(_link.suite.kdf);
      _plaintext(
        HandshakeType.serverHello,
        WireServerHello(
          selectedSuite: _asked,
          suites: suites,
          policyEpoch: epoch,
          nonce: Uint8List(32),
          retry: true,
        ).encode(),
      );
      return;
    }
    _check(selected == hello.shareSuite);
    final encapsulation = await _link.suite.kem.encapsulate(
      _link.suite.kem.publicKeyFromBytes(hello.kemPublic),
    );
    _plaintext(
      HandshakeType.serverHello,
      WireServerHello(
        selectedSuite: selected,
        suites: suites,
        policyEpoch: epoch,
        nonce: Uint8List(32)..fillRange(0, 32, 7),
        kemCiphertext: encapsulation.ciphertext,
      ).encode(),
    );
    _schedule = await KeySchedule.derive(
      _link,
      encapsulation.sharedSecret,
      await _hash(),
    );
    if (epoch > hello.policyEpoch) {
      final offer = WirePolicyOffer(signedPolicy).encode();
      _out.addAll(frameBytes(HandshakeType.policyOffer, offer));
    }
    await _flight();
  }

  Future<void> _flight() async {
    final ref = Uint8List(Fingerprint.length + 8)
      ..setAll(0, identity.fingerprint.bytes);
    ByteData.sublistView(
      ref,
    ).setUint64(Fingerprint.length, refSeq ?? identity.seq);
    await _sealed(
      HandshakeType.identity,
      WireIdentity(keyBundleRef: ref).encode(),
    );
    final signature = await _registry
        .signatureSet(StandardSuites.signatureSetH)
        .sign(identity._keys, latin1Bytes('rp24 server'), await _hash());
    await _sealed(
      HandshakeType.verify,
      WireVerify(wireSignatures(signature)).encode(),
    );
    final mac = await _schedule!.serverFinished(await _hash());
    await _sealed(HandshakeType.finished, WireFinished(mac).encode());
  }

  Future<void> _sealed(int type, Uint8List body, {bool record = true}) async {
    final sent = tamper?.call(type, body) ?? body;
    if (record) _transcript.append(type, sent);
    _out.addAll(await _schedule!.serverHandshake.seal(type, sent));
  }

  void _plaintext(int type, Uint8List body) {
    final sent = tamper?.call(type, body) ?? body;
    _transcript.append(type, sent);
    _out.addAll(frameBytes(type, sent));
  }

  Future<Uint8List> _hash() => _transcript.hash(_link.suite.kdf);

  static void _check(bool rule) {
    if (!rule) throw StateError('the client broke the protocol');
  }
}
