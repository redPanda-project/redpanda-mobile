import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../crypto/api/api.dart';
import '../../crypto/identity/identity.dart';
import '../../crypto/policy/policy.dart';
import '../../crypto/proto/proto.dart';
import '../../crypto/suite/suite.dart';
import 'frame_reader.dart';
import 'frame_type.dart';
import 'handshake_failure.dart';
import 'key_schedule.dart';
import 'record_key.dart';
import 'secure_channel.dart';
import 'transcript.dart';

/// What every handshake of one client shares.
final class HandshakeEnvironment {
  /// The LINK suites of this build.
  final SuiteRegistry registry;

  /// The policy in force at the moment of the call.
  final AppliedPolicy Function() currentPolicy;

  /// Takes a `SignedPolicy` the node has sent and applies it if it is newer
  /// and valid. The handshake waits for it, so it bounds that wait.
  final Future<PolicyResult> Function(Uint8List signedPolicy) acceptPolicy;

  /// The bundles of other identities; its signature set rule must follow the
  /// policy.
  final BundleVerifier bundles;

  /// For the nonce; the KEM keys come from the source of [registry].
  final RandomSource random;

  HandshakeEnvironment({
    required this.registry,
    required this.currentPolicy,
    required this.acceptPolicy,
    required this.bundles,
    required this.random,
  });
}

enum _State {
  start,
  waitServerHello,
  waitIdentity,
  waitVerify,
  waitFinished,
  waitBundle,
  done,

  /// The node had no common suite and is behind: the own policy went out, the
  /// node or the deadline ends the connection.
  alerted,
  failed,
}

/// The dialing side of one protocol-24 handshake of a light client (MS-CA spec
/// §4.2, §4.5): fed with frames, it returns the frames to send and ends in a
/// [SecureChannel] or in a [HandshakeException].
///
/// ```
/// dialer                         node
/// ClientHello           ->
///                       <-       [ServerHello(retry)]
/// [ClientHello]         ->
///                       <-       ServerHello, [PolicyOffer], Identity, Verify, Finished
/// [PolicyOffer]         ->
/// [NeedBundle]          ->
///                       <-       [Identity with the bundle]
/// Finished              ->
/// ```
///
/// A policy the node sends changes nothing when it arrives: the suite and the
/// bundle are judged once more at the end. This side sends its `Finished` only
/// after it has authenticated the node.
///
/// No socket, timer or clock: the caller cuts the frames with a [FrameReader],
/// one at a time, and sends what is returned in that order. [receive] is not
/// called again before its future has completed; [abort] may come at any time.
/// Java: `im.redpanda.transport.v24.HandshakeV24`.
final class Handshake {
  static final Uint8List _serverContext = latin1Bytes('rp24 server');
  static const int _nonceLength = 32;
  static const int _maxSuites = 16;
  static const int _refLength = Fingerprint.length + 8;

  final HandshakeEnvironment _env;
  final int _clientType;
  final int _listenPort;

  /// The identity expected at the other end; null for any.
  final Fingerprint? expectedFingerprint;

  /// The policy of the start: the one of the own hello, and the one sent.
  late final AppliedPolicy _held;
  late final LinkNegotiator _negotiator;
  final Transcript _transcript = Transcript();

  _State _state = _State.start;
  bool _started = false;
  HandshakeFailure? _failure;
  SecureChannel? _established;

  late NegotiatedLink _link;
  int _selected = 0;

  /// The last hello sent.
  WireClientHello? _hello;

  /// The private KEM key until the final `ServerHello`.
  PrivateKey? _ephemeral;

  /// The retry that was followed.
  WireServerHello? _retry;

  KeySchedule? _schedule;
  int _peerEpoch = 0;
  List<int> _peerSuites = const [];
  bool _policyReceived = false;
  bool _appliedPolicy = false;
  bool _alerted = false;
  Fingerprint? _peer;
  int _peerSeq = 0;
  VerifiedBundle? _peerBundle;
  Uint8List? _signedHash;
  SignatureBlock? _peerSignature;

  Handshake(HandshakeEnvironment environment, {this.expectedFingerprint})
    : _env = environment,
      _clientType = 1,
      _listenPort = 0;

  /// With another `client_type` and `listen_port`, to replay the vectors of a
  /// dialing node up to its own flight, which needs an identity.
  @visibleForTesting
  Handshake.withClientType(
    HandshakeEnvironment environment, {
    required this._clientType,
    required this._listenPort,
    this.expectedFingerprint,
  }) : _env = environment;

  /// The result, once the handshake is done. It belongs to the caller.
  SecureChannel? get established => _established;

  /// Why the handshake failed; null if it has not, or was given up by [abort].
  HandshakeFailure? get failure => _failure;

  /// Whether the node has answered with an `Alert`, which is not
  /// authenticated.
  bool get alerted => _alerted;

  /// Whether a policy newer than the one held at the start was in force after
  /// this side had handed on the policy of the node, whoever applied it.
  bool get appliedPolicy => _appliedPolicy;

  /// The policy epoch of the own hello; 0 before [start].
  int get ownEpoch => _hello?.policyEpoch ?? 0;

  /// The policy epoch of the node's final hello; 0 before it.
  int get peerEpoch => _peerEpoch;

  /// The suites the node accepts, as its final hello lists them.
  List<int> get peerSuites => _peerSuites;

  /// The suite numbers accepted under the policy of the own hello.
  List<int> get acceptedSuites => _negotiator.acceptance();

  /// The key schedule, to see that it is erased.
  @visibleForTesting
  KeySchedule? get schedule => _schedule;

  /// Whether the private KEM key is still referenced.
  @visibleForTesting
  bool get holdsEphemeralKey => _ephemeral != null;

  /// The `ClientHello` frame, to send as soon as the connection stands.
  Future<Uint8List> start() {
    if (_started) throw StateError('the handshake was started already');
    _started = true;
    return _guard(_clientHello);
  }

  Future<Uint8List> _clientHello() async {
    _held = _env.currentPolicy();
    _negotiator = LinkNegotiator(_env.registry, _held);
    final offer = _negotiator.offer();
    _require(offer.isNotEmpty, HandshakeFailure.noCommonSuite);
    _selected = offer.first;
    _link = _negotiator.select(_selected)!;
    final kemPublic = await _alive(_newKemKey());
    final hello = WireClientHello(
      clientType: _clientType,
      suites: offer,
      policyEpoch: _held.epoch,
      nonce: _env.random.bytes(_nonceLength),
      shareSuite: _selected,
      kemPublic: kemPublic,
      listenPort: _listenPort,
    );
    _hello = hello;
    final frame = _plaintext(HandshakeType.clientHello, hello.encode());
    _state = _State.waitServerHello;
    return frame;
  }

  /// Whether a frame of this type may come now: the predicate of the frame
  /// reader.
  bool accepts(int type) => switch (type) {
    HandshakeType.policyOffer => _policyDue,
    HandshakeType.serverHello => _state == _State.waitServerHello,
    HandshakeType.alert => _state == _State.waitServerHello && _retry == null,
    HandshakeType.identity =>
      _state == _State.waitIdentity || _state == _State.waitBundle,
    HandshakeType.verify => _state == _State.waitVerify,
    HandshakeType.finished => _state == _State.waitFinished,
    _ => false,
  };

  /// One `PolicyOffer`, from a node whose hello named a higher epoch, until its
  /// `Finished`. The epoch is known only after its final hello.
  bool get _policyDue =>
      (_state == _State.waitIdentity ||
          _state == _State.waitVerify ||
          _state == _State.waitFinished) &&
      !_policyReceived &&
      _peerEpoch > _held.epoch;

  /// The smallest `length` of the next frame of this type: the tag length of
  /// an encrypted frame.
  int minimumLength(int type) =>
      _schedule == null || type == HandshakeType.policyOffer
      ? 0
      : _link.suite.aead.tagLength;

  /// The largest `length` of a frame of a type [accepts] names.
  int maximumLength(int type) =>
      HandshakeType.maxLength(type, _env.registry.handshakeLimits);

  /// Processes the next frame and returns the frames to send, in this order.
  /// Throws [HandshakeException] if the connection has to be closed; this side
  /// is dead then.
  Future<List<Uint8List>> receive(Frame frame) {
    if (_state == _State.done) throw StateError('the handshake is done');
    return _guard(() async {
      if (_state == _State.failed) {
        throw HandshakeException(_failure ?? HandshakeFailure.aborted);
      }
      _require(accepts(frame.type), HandshakeFailure.unexpectedType);
      final send = <Uint8List>[];
      switch (frame.type) {
        case HandshakeType.policyOffer:
          await _alive(_policyOffer(frame.body));
        case HandshakeType.alert:
          await _alive(_alert(frame.body, send));
        case HandshakeType.serverHello:
          await _alive(_serverHello(frame.body, send));
        default:
          final body = await _alive(_open(frame));
          await _alive(switch (frame.type) {
            HandshakeType.identity when _state == _State.waitBundle =>
              _deliveredBundle(body, send),
            HandshakeType.identity => _ref(body),
            HandshakeType.verify => _verify(body),
            _ => _finished(body, send),
          });
      }
      return send;
    });
  }

  /// Ends an unfinished handshake whose next frame header the [FrameReader] has
  /// refused: [abort], but [failure] records why.
  void refuseFrame(FrameFault fault) {
    if (_state == _State.done || _state == _State.failed) return;
    _failure = HandshakeFailure.ofFrameFault(fault);
    _die();
  }

  /// Gives up an unfinished handshake, for a closed connection or a passed
  /// deadline, and erases its keys. A running call ends with
  /// [HandshakeFailure.aborted]. Does nothing once the handshake is done: the
  /// keys then belong to [established].
  void abort() {
    if (_state != _State.done) _die();
  }

  /// Runs one call: whatever it throws ends the handshake.
  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      // abort() before the call
      if (_state == _State.failed && _failure == null) {
        throw HandshakeException(HandshakeFailure.aborted);
      }
      return await call();
    } catch (e) {
      // What an abort has broken under a running call is not reported as such.
      if (_state == _State.failed && _failure == null) {
        throw HandshakeException(HandshakeFailure.aborted);
      }
      final error = switch (e) {
        HandshakeException() => e,
        RecordException() => HandshakeException(HandshakeFailure.recordFailed),
        _ => HandshakeException(HandshakeFailure.internalError),
      };
      _failure ??= error.failure;
      _die();
      throw error;
    }
  }

  /// Every await of a handshake goes through here: after [abort] nothing more
  /// happens, and [discard] erases a result that came too late.
  Future<T> _alive<T>(Future<T> step, [void Function(T)? discard]) async {
    final result = await step;
    if (_state == _State.failed) {
      discard?.call(result);
      throw HandshakeException(HandshakeFailure.aborted);
    }
    return result;
  }

  /// A new key pair for [_link]; its public key.
  Future<Uint8List> _newKemKey() async {
    final pair = await _alive(_link.suite.kem.generateKeyPair());
    // The bytes of a PrivateKey cannot be overwritten; only the reference goes.
    _ephemeral = pair.privateKey;
    return pair.publicKey.bytes;
  }

  Future<void> _serverHello(Uint8List body, List<Uint8List> send) async {
    final answer = _parse(() => WireServerHello.parse(body));
    _checkServerHello(answer);
    final retry = _retry;
    _require(
      retry == null ||
          (!answer.retry &&
              _sameNumbers(answer.suites, retry.suites) &&
              answer.policyEpoch == retry.policyEpoch),
      HandshakeFailure.badRetry,
    );
    if (answer.retry) {
      await _alive(_followRetry(answer, body, send));
      return;
    }
    final kem = _link.suite.kem;
    final Uint8List secret;
    try {
      secret = await _alive(
        kem.decapsulate(_ephemeral!, answer.kemCiphertext),
        _wipe,
      );
    } on KemException {
      throw HandshakeException(HandshakeFailure.kemDecapsulationRejected);
    }
    _ephemeral = null;
    try {
      _transcript.append(HandshakeType.serverHello, body);
      final hash = await _alive(_transcriptHash());
      _schedule = await _alive<KeySchedule>(
        KeySchedule.derive(_link, secret, hash),
        _eraseSchedule,
      );
    } finally {
      _wipe(secret);
    }
    _peerEpoch = answer.policyEpoch;
    _peerSuites = List.unmodifiable(answer.suites);
    if (_held.epoch > _peerEpoch) send.add(_policyFrame());
    _state = _State.waitIdentity;
  }

  /// The rules of a `ServerHello`, by its own `retry` flag.
  void _checkServerHello(WireServerHello hello) {
    _require(hello.nonce.length == _nonceLength, HandshakeFailure.badNonce);
    final suites = hello.suites;
    _require(
      suites.isNotEmpty && suites.length <= _maxSuites,
      HandshakeFailure.badSuiteList,
    );
    _require(
      suites.every((suite) => suite <= 0xFFFF),
      HandshakeFailure.badSuiteId,
    );
    _require(
      suites.toSet().length == suites.length,
      HandshakeFailure.duplicateSuite,
    );
    // a u64 above 2^63-1 reads as negative
    _require(hello.policyEpoch > 0, HandshakeFailure.badPolicyEpoch);
    final selected = hello.selectedSuite;
    final shared = _hello!.shareSuite;
    _require(
      (hello.retry
              ? selected != shared && _hello!.suites.contains(selected)
              : selected == shared) &&
          suites.contains(selected),
      HandshakeFailure.badSelectedSuite,
    );
    _require(
      hello.kemCiphertext.length ==
          (hello.retry ? 0 : _link.suite.kem.ciphertextLength),
      HandshakeFailure.kemWrongLength,
    );
  }

  /// The second hello: the first one with a key share of the suite the node
  /// has selected.
  Future<void> _followRetry(
    WireServerHello retry,
    Uint8List body,
    List<Uint8List> send,
  ) async {
    final link = _negotiator.select(retry.selectedSuite);
    _require(link != null, HandshakeFailure.badSelectedSuite);
    _link = link!;
    _selected = retry.selectedSuite;
    final kemPublic = await _alive(_newKemKey());
    final first = _hello!;
    final hello = WireClientHello(
      clientType: first.clientType,
      suites: first.suites,
      policyEpoch: first.policyEpoch,
      nonce: first.nonce,
      shareSuite: _selected,
      kemPublic: kemPublic,
      listenPort: first.listenPort,
    );
    _hello = hello;
    _retry = retry;
    await _alive(_transcript.retry(_link.suite.kdf));
    _transcript.append(HandshakeType.serverHello, body);
    send.add(_plaintext(HandshakeType.clientHello, hello.encode()));
  }

  /// Hands the node's policy on. Whether it changes anything is judged where
  /// the suite and the bundle are judged, at the end.
  Future<void> _policyOffer(Uint8List body) async {
    final offer = _parse(() => WirePolicyOffer.parse(body));
    final result = await _alive(_acceptPolicy(offer.signedPolicy));
    _policyReceived = true;
    _require(
      !result.countsAgainstSender(_peerEpoch),
      HandshakeFailure.policyRejected,
    );
  }

  /// The node accepts none of the offered suites. Its policy is taken like any
  /// other; this side closes, unless the node is the one behind.
  Future<void> _alert(Uint8List body, List<Uint8List> send) async {
    final alert = _parse(() => WireAlert.parse(body));
    _require(alert.code == 1, HandshakeFailure.badAlert);
    _alerted = true;
    final result = await _alive(_acceptPolicy(alert.signedPolicy));
    // While the own store fails, the epochs are not compared, and the answer is
    // notStored for an older one too.
    final older =
        result.decision == PolicyDecision.lowerEpoch ||
        result.decision == PolicyDecision.belowFloor ||
        (result.decision == PolicyDecision.notStored && result.epoch > 0);
    _require(
      older && result.epoch < _held.epoch,
      HandshakeFailure.noCommonSuite,
    );
    _ephemeral = null;
    send.add(_policyFrame());
    _state = _State.alerted;
  }

  Future<PolicyResult> _acceptPolicy(Uint8List signedPolicy) async {
    final result = await _env.acceptPolicy(signedPolicy);
    // noted also if the handshake was aborted meanwhile
    _appliedPolicy |= _env.currentPolicy().epoch > _held.epoch;
    return result;
  }

  /// `PolicyOffer`: in plaintext and not part of the transcript.
  Uint8List _policyFrame() => frameBytes(
    HandshakeType.policyOffer,
    WirePolicyOffer(_held.signedPolicy).encode(),
  );

  Future<void> _ref(Uint8List body) async {
    final identity = _parse(() => WireIdentity.parse(body));
    final ref = identity.keyBundleRef;
    _require(
      identity.signedKeyBundle.isEmpty && ref.length == _refLength,
      HandshakeFailure.badIdentity,
    );
    _peerSeq = ByteData.sublistView(ref).getInt64(Fingerprint.length);
    _require(_peerSeq > 0, HandshakeFailure.badIdentity);
    final peer = _peer = Fingerprint(
      Uint8List.sublistView(ref, 0, Fingerprint.length),
    );
    if (expectedFingerprint != null && expectedFingerprint != peer) {
      throw HandshakeException(HandshakeFailure.pinMismatch, found: peer);
    }
    _transcript.append(HandshakeType.identity, body);
    _signedHash = await _alive(_transcriptHash());
    final resolution = await _alive(_env.bundles.resolve(peer, _peerSeq));
    _require(
      resolution.state != RefState.outdated,
      HandshakeFailure.refOutdated,
    );
    _require(
      resolution.state != RefState.refused,
      HandshakeFailure.bundleUnacceptable,
    );
    _peerBundle = resolution.bundle;
    _state = _State.waitVerify;
  }

  Future<void> _verify(Uint8List body) async {
    final verify = _parse(() => WireVerify.parse(body));
    final entries = verify.transcriptSig;
    _require(
      entries.isNotEmpty &&
          entries.length <= _env.registry.bundleLimits.maxSigKeys,
      HandshakeFailure.badSignatureBlock,
    );
    try {
      _peerSignature = signatureBlock(entries);
    } on MalformedCryptoMessageException {
      throw HandshakeException(HandshakeFailure.badSignatureBlock);
    }
    _transcript.append(HandshakeType.verify, body);
    _state = _State.waitFinished;
  }

  Future<void> _finished(Uint8List body, List<Uint8List> send) async {
    final mac = _parse(() => WireFinished.parse(body)).mac;
    _require(
      mac.length == _link.suite.kdf.hashLength,
      HandshakeFailure.macMismatch,
    );
    final hash = await _alive(_transcriptHash());
    _require(
      await _alive(_schedule!.verifyServerFinished(hash, mac)),
      HandshakeFailure.macMismatch,
    );
    _transcript.append(HandshakeType.finished, body);
    if (_peerBundle != null) {
      await _alive(_authenticate(send));
      return;
    }
    send.add(await _alive(_seal(HandshakeType.needBundle, Uint8List(0))));
    _state = _State.waitBundle;
  }

  Future<void> _deliveredBundle(Uint8List body, List<Uint8List> send) async {
    final identity = _parse(() => WireIdentity.parse(body));
    _require(
      identity.keyBundleRef.isEmpty && identity.signedKeyBundle.isNotEmpty,
      HandshakeFailure.badIdentity,
    );
    try {
      _peerBundle = await _alive(
        _env.bundles.verifyAnnounced(
          identity.signedKeyBundle,
          fingerprint: _peer!,
          seq: _peerSeq,
          signature: _peerSignature!,
        ),
      );
    } on BundleException catch (e) {
      throw HandshakeException(_bundleFailure(e.reason));
    }
    await _alive(_authenticate(send));
  }

  static HandshakeFailure _bundleFailure(BundleReason reason) =>
      switch (reason) {
        BundleReason.unexpectedRef => HandshakeFailure.bundleMismatch,
        BundleReason.signatureAlgorithms => HandshakeFailure.signatureInvalid,
        // an honest node can run into these: clocks, another connection,
        // another policy, a newer build
        BundleReason.expired ||
        BundleReason.notAfterTooFar ||
        BundleReason.sigSet ||
        BundleReason.sigKeyUnknownAlgorithm ||
        BundleReason.seqNotHigher => HandshakeFailure.bundleUnacceptable,
        _ => HandshakeFailure.bundleRefused,
      };

  /// The node's signature, then the end: the policy of this moment, the own
  /// `Finished` and the traffic keys.
  Future<void> _authenticate(List<Uint8List> send) async {
    final bundle = _peerBundle!;
    _require(
      await _alive(
        _env.bundles.verifySignature(
          bundle,
          _serverContext,
          _signedHash!,
          _peerSignature!,
        ),
      ),
      HandshakeFailure.signatureInvalid,
    );
    // Before the judgements, so that all of them are of one moment.
    final resolution = await _alive(_env.bundles.resolve(_peer!, _peerSeq));
    _require(
      _negotiator.stillAcceptable(_link, _env.currentPolicy()),
      HandshakeFailure.suiteNotAccepted,
    );
    _require(
      _env.bundles.isAcceptable(bundle),
      HandshakeFailure.bundleUnacceptable,
    );
    // another connection may have brought a newer bundle of the node meanwhile
    _require(
      resolution.state != RefState.outdated,
      HandshakeFailure.refOutdated,
    );

    final schedule = _schedule!;
    final mac = await _alive(
      schedule.clientFinished(await _alive(_transcriptHash())),
    );
    final finished = WireFinished(mac).encode();
    _transcript.append(HandshakeType.finished, finished);
    send.add(await _alive(_seal(HandshakeType.finished, finished)));
    final traffic = await _alive(
      schedule.traffic(await _alive(_transcriptHash())),
    );
    _eraseSchedule(schedule);
    _established = SecureChannel(
      suiteName: _env.registry.suiteRows
          .firstWhere((row) => row.id == _link.suite.id)
          .name,
      suite: _selected,
      bundle: bundle,
      tagLength: _link.suite.aead.tagLength,
      send: traffic.client,
      receive: traffic.server,
    );
    _state = _State.done;
  }

  Future<Uint8List> _transcriptHash() => _transcript.hash(_link.suite.kdf);

  Uint8List _plaintext(int type, Uint8List body) {
    _transcript.append(type, body);
    return frameBytes(type, body);
  }

  Future<Uint8List> _seal(int type, Uint8List body) =>
      _schedule!.clientHandshake.seal(type, body);

  Future<Uint8List> _open(Frame frame) =>
      _schedule!.serverHandshake.open(frame.type, frame.body);

  void _die() {
    _state = _State.failed;
    _ephemeral = null;
    final schedule = _schedule;
    if (schedule != null) _eraseSchedule(schedule);
  }

  static void _eraseSchedule(KeySchedule schedule) {
    schedule.erase();
    schedule.serverHandshake.erase();
    schedule.clientHandshake.erase();
  }

  static void _wipe(Uint8List secret) => secret.fillRange(0, secret.length, 0);

  /// Reads a message of the node.
  static T _parse<T>(T Function() parse) {
    try {
      return parse();
    } on MalformedCryptoMessageException {
      throw HandshakeException(HandshakeFailure.malformedMessage);
    } on ArgumentError {
      throw HandshakeException(HandshakeFailure.malformedMessage);
    }
  }

  static bool _sameNumbers(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static void _require(bool rule, HandshakeFailure failure) {
    if (!rule) throw HandshakeException(failure);
  }
}
