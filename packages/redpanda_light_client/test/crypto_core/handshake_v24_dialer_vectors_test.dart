/// The cross-language vectors of the protocol-24 handshake replayed by the
/// state machine of the dialing side: `handshake-v24.json` and
/// `handshake-v24-flows.json`. A light-client case runs to the end, its own
/// frames byte for byte; the case of a dialing node runs up to the node's own
/// flight, which needs an identity. Every `mustFail` and `goesOn` entry for
/// the dialer is played; the others are listed below.
///
/// The transcript shows in the MACs and in the keys of the frames.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/network/v24/frame_reader.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:redpanda_light_client/src/network/v24/handshake.dart';
import 'package:redpanda_light_client/src/network/v24/handshake_failure.dart';
import 'package:redpanda_light_client/src/network/v24/record_key.dart';
import 'package:redpanda_light_client/src/network/v24/secure_channel.dart';
import 'package:test/test.dart';

import 'support/hex.dart';
import 'support/policy_fixtures.dart';
import 'support/test_random_sources.dart';

typedef _Json = Map<String, dynamic>;

const _directory = 'test/crypto_core/vectors/redpandaj';
const _fromNode = 'acceptor-to-dialer';

/// The case the app cannot replay: the field nobody knows is in the messages
/// of the dialer, which only a sender of those bytes has.
const _caseOfOtherBytes = 'l-h2-node-node-unknown-fields';

/// The entries the app cannot meet, by name.
const _forTheAccepting = 'for the accepting side; the app only dials';
const _forADialingNode =
    'a dialing node answers one NeedBundle after its flight; the app has no '
    'bundle (need-bundle-at-light-client is its case)';
const Map<String, String> _notForTheApp = {
  'wrong-mac-at-acceptor': _forTheAccepting,
  'wrong-signature-0201-at-acceptor': _forTheAccepting,
  'wrong-signature-0203-at-acceptor': _forTheAccepting,
  'one-signature-missing-at-acceptor': _forTheAccepting,
  'bad-tag-finished-at-acceptor': _forTheAccepting,
  'client-suites-list-changed': _forTheAccepting,
  'share-suite-not-first': _forTheAccepting,
  'duplicate-suite-in-client-hello': _forTheAccepting,
  'kem-public-too-short': _forTheAccepting,
  'kem-public-too-long': _forTheAccepting,
  'light-client-sends-identity': _forTheAccepting,
  'need-bundle-after-done-at-acceptor': _forTheAccepting,
  'body-in-pong': _forTheAccepting,
  'oversize-client-hello': _forTheAccepting,
  'oversize-need-bundle': _forTheAccepting,
  'oversize-pong': _forTheAccepting,
  'second-need-bundle-at-acceptor': _forTheAccepting,
  'client-hello-after-done': _forTheAccepting,
  'policy-epoch-too-large': _forTheAccepting,
  'too-many-suites': _forTheAccepting,
  'suite-id-too-large': _forTheAccepting,
  'client-type-unknown': _forTheAccepting,
  'listen-port-too-large': _forTheAccepting,
  'second-hello-client-type': _forTheAccepting,
  'second-hello-suites-reordered': _forTheAccepting,
  'second-hello-suites-shortened': _forTheAccepting,
  'second-hello-epoch': _forTheAccepting,
  'second-hello-nonce': _forTheAccepting,
  'second-hello-listen-port': _forTheAccepting,
  'second-hello-share-suite': _forTheAccepting,
  'second-hello-kem-public-length': _forTheAccepting,
  'third-client-hello': _forTheAccepting,
  'client-hello-after-alert': _forTheAccepting,
  'offer-after-alert-not-due': _forTheAccepting,
  'second-offer-at-acceptor': _forTheAccepting,
  'offer-not-due-at-acceptor': _forTheAccepting,
  'lower-seq-at-acceptor': _forTheAccepting,
  'early-frames-over-the-limit': _forTheAccepting,
  'early-ping-before-finished': _forTheAccepting,
  'higher-seq-at-acceptor': _forTheAccepting,
  'early-frames-at-the-limit': _forTheAccepting,
  'need-bundle-after-traffic-at-dialer': _forADialingNode,
  'second-need-bundle-at-dialer': _forADialingNode,
};

_Json _load(String name, String hash) {
  final bytes = File('$_directory/$name').readAsBytesSync();
  if (sha256.convert(bytes).toString() != hash) {
    throw StateError('$name is not the file this test was written for');
  }
  return jsonDecode(utf8.decode(bytes)) as _Json;
}

List<_Json> _objects(Object? list) => (list as List).cast<_Json>();

final Map<String, int> _types = {
  'CLIENT_HELLO': HandshakeType.clientHello,
  'SERVER_HELLO': HandshakeType.serverHello,
  'POLICY_OFFER': HandshakeType.policyOffer,
  'IDENTITY': HandshakeType.identity,
  'NEED_BUNDLE': HandshakeType.needBundle,
  'VERIFY': HandshakeType.verify,
  'FINISHED': HandshakeType.finished,
  'ALERT': HandshakeType.alert,
  'PING': Command24.ping.byte,
  'PONG': Command24.pong.byte,
  'UNKNOWN': 0xfe,
};

/// `signatureInvalid` as the vectors write it: `SIGNATURE_INVALID`.
String _javaName(HandshakeFailure failure) => failure.name
    .replaceAllMapped(RegExp('[A-Z]'), (m) => '_${m[0]}')
    .toUpperCase();

/// The edits are ascending and refer to the unedited input.
Uint8List _edit(Uint8List input, List<dynamic> edits) {
  final out = input.toList();
  for (final edit in edits.reversed.cast<_Json>()) {
    final offset = edit['offset'] as int;
    out.replaceRange(
      offset,
      offset + (edit['delete'] as int),
      unhex(edit['insert'] as String),
    );
  }
  return Uint8List.fromList(out);
}

/// The app side of one case: the handshake, then the channel, fed with bytes.
class _Dialer {
  _Dialer(this.handshake);

  final Handshake handshake;
  final FrameReader reader = FrameReader();

  /// Every frame sent, but traffic.
  final List<Uint8List> sent = [];
  HandshakeException? error;

  SecureChannel? get channel => handshake.established;

  Future<void> start() async => sent.add(await handshake.start());

  /// Takes the bytes of one frame; false if it is not complete.
  Future<bool> take(List<int> wire) async {
    reader.feed(wire);
    final channel = this.channel;
    try {
      final Frame? frame;
      try {
        frame = reader.next(
          accepts: channel?.accepts ?? handshake.accepts,
          maxLength: channel?.maximumLength ?? handshake.maximumLength,
          minLength: channel?.minimumLength ?? handshake.minimumLength,
        );
      } on FrameException catch (e) {
        handshake.refuseFrame(e.fault);
        channel?.close();
        throw HandshakeException(HandshakeFailure.ofFrameFault(e.fault));
      }
      if (frame == null) return false;
      if (channel == null) {
        sent.addAll(await handshake.receive(frame));
      } else {
        await channel.open(frame);
      }
    } on HandshakeException catch (e) {
      error = e;
    }
    return true;
  }
}

void main() {
  final base = _load(
    'handshake-v24.json',
    '40a1355ee30e57c47b446deef9214dc412011d9075280de6416734086bda1e29',
  );
  final flows = _load(
    'handshake-v24-flows.json',
    'eb246c7fba6195cce843babab84c3809ff329f459cf2272a51ed581e4c63b482',
  );
  final bundles = _objects(
    _load(
      'key-bundle.json',
      '08c9d0126b92d3ffdf68f83d79d4d708f0c2ab240b8b1407ed54b74586223763',
    )['bundles'],
  );
  final policies = {
    for (final policy in _objects(
      _load(
        'policy.json',
        '9a4d262360cc403167f8f6130049f9f891004acf96842ea0b217160a7df00f5a',
      )['policies'],
    ))
      policy['name'] as String: unhex(policy['signedPolicy'] as String),
  };
  final rootJson = File(
    '$_directory/policy-root-testnet.json',
  ).readAsStringSync();

  /// The policy service of the dialer of [inputs], holding its policy.
  Future<PolicyService> service(_Json dialer) async {
    final name = dialer['policy'] as String?;
    if (name != null) {
      final registry = SuiteRegistry.standard(StandardCryptoProvider());
      final root = parsePolicyRoot(registry, rootJson);
      return PolicyService.create(
        registry,
        TrustedRoot(root.profile, 1, policies[name]!),
        MemoryPolicyStore(),
      );
    }
    // `handshake-v24.json` names no policy, only its epoch and order; none of
    // its cases sends one.
    final signer = await TestPolicies.create();
    final suites = [
      for (final s in dialer['suites'] as List) int.parse('$s', radix: 16),
    ];
    final epoch = dialer['policyEpoch'] as int;
    return PolicyService.create(
      signer.registry,
      TrustedRoot(
        signer.profile(testnetProfile),
        1,
        await signer.signed(
          epoch,
          rules: {suites[0]: 2, suites[1]: 1, 0x0201: 2, 0x0301: 2},
        ),
      ),
      MemoryPolicyStore(),
    );
  }

  Future<(_Dialer, PolicyService)> dialer(_Json file, _Json testCase) async {
    final inputs = testCase['inputs'] as _Json;
    final own = inputs['dialer'] as _Json;
    final node = inputs['acceptor'] as _Json;
    final random = FixedRandomSource([
      unhex(inputs['kemSeed'] as String),
      unhex(own['nonce'] as String),
      if (inputs['retryKemSeed'] case final String seed) unhex(seed),
    ]);
    final ships = (own['ships'] as List?)
        ?.map((s) => int.parse('$s', radix: 16))
        .toSet();
    final registry = SuiteRegistry(
      provider: StandardCryptoProvider(random: random),
      algorithms: StandardSuites.algorithms,
      suites: [
        for (final row in StandardSuites.suites)
          if (ships == null ||
              row.layer != Layer.link ||
              ships.any((s) => row.id == SuiteId.fromWire(s)))
            row,
      ],
      signatureSchemes: StandardSuites.signatureSchemes,
      signatureSets: StandardSuites.signatureSets,
      anchorSets: StandardSuites.anchorSets,
      fixedPurpose: StandardSuites.fixedPurpose,
      bundleLimits: StandardSuites.bundleLimits,
      policyLimits: StandardSuites.policyLimits,
      handshakeLimits: StandardSuites.handshakeLimits,
      rootProfiles: StandardSuites.rootProfiles,
    );
    final policy = await service(own);
    final now = file['now'] as int;
    final verifier = BundleVerifier(
      registry: registry,
      unixSeconds: () => now,
      acceptsSigSet: (ids) => policy.current.acceptsSigSet(ids),
    );
    if ((own['knowsPeer'] as bool?) ?? true) {
      await verifier.verify(
        unhex(bundles[node['bundle'] as int]['signedBundle'] as String),
      );
    }
    final environment = HandshakeEnvironment(
      registry: registry,
      currentPolicy: () => policy.current,
      acceptPolicy: policy.accept,
      bundles: verifier,
      random: random,
    );
    final handshake = own['bundle'] == null
        ? Handshake(environment)
        : Handshake.withClientType(
            environment,
            clientType: 0,
            listenPort: own['listenPort'] as int,
          );
    return (_Dialer(handshake), policy);
  }

  Uint8List referenced(_Json ref) => switch (ref['file']) {
    'policy.json' => policies[ref['policy']]!,
    'key-bundle.json' => unhex(
      bundles[ref['bundle'] as int]['signedBundle'] as String,
    ),
    final other => throw StateError('unknown file $other'),
  };

  /// The bytes of a frame of a case or of an entry's `frames`.
  Future<Uint8List> wireOf(_Json testCase, _Json frame) async {
    if (frame['base'] case final int index) {
      return _edit(
        await wireOf(testCase, _objects(testCase['frames'])[index]),
        frame['edits'] as List,
      );
    }
    if (frame['wire'] case final String wire) return unhex(wire);
    final type = _types[frame['type']]!;
    final body = frame['body'] != null
        ? unhex(frame['body'] as String)
        : Uint8List.fromList([
            ...unhex(frame['bodyPrefix'] as String),
            ...referenced(frame['bodyRef'] as _Json),
          ]);
    final name = frame['key'] as String?;
    if (name == null) return frameBytes(type, body);
    final provider = StandardCryptoProvider();
    final registry = SuiteRegistry.standard(provider);
    final suite = SuiteId.fromWire(
      int.parse(testCase['suite'] as String, radix: 16),
    );
    final keys = (testCase['keys'] as _Json)[name] as _Json;
    final key = RecordKey(
      registry.link(suite).aead,
      unhex(keys['key'] as String),
      unhex(keys['iv'] as String),
      suite.toBytes(),
    )..counter = frame['counter'] as int;
    final wire = await key.seal(type, body);
    expect(wire.length, frame['wireLength']);
    expect(sha256.convert(wire).toString(), frame['wireSha256']);
    return wire;
  }

  /// Plays the frames of [testCase] below [until], comparing what is sent, and
  /// returns how many of the sent frames were compared. The case of a dialing
  /// node ends before its own flight.
  Future<int> play(_Json testCase, _Dialer side, int until) async {
    final frames = _objects(testCase['frames']);
    final inputs = testCase['inputs'] as _Json;
    final node = (inputs['dialer'] as _Json)['bundle'] != null;
    await side.start();
    var sent = 0;
    Future<void> expectSent(_Json frame) async {
      expect(side.sent.length, greaterThan(sent), reason: '${frame['type']}');
      expect(
        hex(side.sent[sent++]),
        hex(await wireOf(testCase, frame)),
        reason: '${frame['type']} of the dialer',
      );
    }

    for (var i = 0; i < until && i < frames.length; i++) {
      final frame = frames[i];
      final type = frame['type'] as String;
      if (frame['direction'] == _fromNode) {
        expect(await side.take(await wireOf(testCase, frame)), isTrue);
        if (side.error != null) return sent;
        continue;
      }
      if (node && (type == 'IDENTITY' || type == 'VERIFY')) return sent;
      if (node && type == 'FINISHED') return sent;
      final channel = side.channel;
      if (channel != null && !HandshakeType.includes(_types[type]!)) {
        // The app sends no unknown type, which only takes a counter here.
        final wire = await channel.seal(Command24.ping);
        if (type == 'PING') {
          expect(hex(wire), hex(await wireOf(testCase, frame)));
        }
        if (type == 'PONG') {
          expect(channel.accepts(Command24.ping.byte), isTrue);
        }
        continue;
      }
      await expectSent(frame);
    }
    return sent;
  }

  for (final (file, count) in [(base, 6), (flows, 15)]) {
    group('${file['file']}', () {
      final cases = _objects(file['cases']);
      test('has all its cases', () {
        expect(cases, hasLength(count));
        for (final testCase in cases) {
          if (testCase['name'] == _caseOfOtherBytes) {
            expect(testCase['unknownFieldsFrom'], 'dialer');
          }
        }
      });

      for (final testCase in cases) {
        if (testCase['name'] == _caseOfOtherBytes) {
          continue;
        }
        test(testCase['name'] as String, () async {
          final (side, policy) = await dialer(file, testCase);
          final own = (testCase['inputs'] as _Json)['dialer'] as _Json;
          final compared = await play(
            testCase,
            side,
            _objects(testCase['frames']).length,
          );
          if (own['bundle'] == null) {
            expect(side.sent, hasLength(compared), reason: 'no frame more');
          } else {
            expect(side.error, isNull);
            return;
          }
          final end = (testCase['end'] as _Json?)?['dialer'] ?? 'DONE';
          switch (end) {
            case 'DONE':
              expect(side.error, isNull);
              expect(side.channel, isNotNull);
              expect(
                hex(side.channel!.fingerprint.bytes),
                (testCase['authenticatedPeer'] as _Json)['dialer'],
              );
              expect(
                side.channel!.suite,
                int.parse(testCase['suite'] as String, radix: 16),
              );
            case 'ALERTED':
              expect(side.error, isNull);
              expect(side.channel, isNull);
              expect(side.handshake.alerted, isTrue);
              expect(side.handshake.failure, isNull);
            default:
              expect(_javaName(side.error!.failure), end);
              expect(side.channel, isNull);
          }
          final after = (testCase['policyEpochAfter'] as _Json?)?['dialer'];
          if (after != null) expect(policy.current.epoch, after);
        });
      }

      for (final entry in _objects(file['mustFail'])) {
        final name = entry['name'] as String;
        if (_notForTheApp.containsKey(name)) continue;
        test('mustFail $name', () async {
          expect(entry['receiver'], 'dialer');
          final testCase = cases[entry['case'] as int];
          final (side, policy) = await dialer(file, testCase);
          await play(testCase, side, entry['at'] as int);
          expect(side.error, isNull);
          final sentBefore = side.sent.length;
          final frames = _objects(entry['frames']);
          for (final (i, frame) in frames.indexed) {
            expect(side.error, isNull, reason: 'before frame $i');
            expect(
              await side.take(await wireOf(testCase, frame)),
              isTrue,
              reason: 'frame $i is not complete',
            );
          }
          expect(side.error, isNotNull, reason: 'the last frame closes');
          expect(_javaName(side.error!.failure), entry['expect']);
          if (entry['policyEpochAfter'] case final int epoch) {
            expect(policy.current.epoch, epoch);
          }
          // nothing is sent with or after the failing frame
          final channel = side.channel;
          if (channel != null) {
            expect(channel.accepts(Command24.ping.byte), isFalse);
            await expectLater(
              channel.seal(Command24.ping),
              throwsA(isA<StateError>()),
            );
          } else {
            expect(side.handshake.failure, side.error!.failure);
            expect(side.handshake.accepts(HandshakeType.identity), isFalse);
            // frames before the last one may have been answered
            expect(side.sent.length, lessThanOrEqualTo(sentBefore + 2));
          }
        });
      }

      for (final entry in _objects(file['goesOn'] ?? const [])) {
        final name = entry['name'] as String;
        if (_notForTheApp.containsKey(name)) continue;
        test('goesOn $name', () async {
          expect(entry['receiver'], 'dialer');
          final testCase = cases[entry['case'] as int];
          final (side, policy) = await dialer(file, testCase);
          await play(testCase, side, entry['at'] as int);
          for (final frame in _objects(entry['frames'])) {
            await side.take(await wireOf(testCase, frame));
            expect(side.error, isNull);
          }
          expect(entry['state'], 'DONE');
          expect(side.channel, isNotNull);
          expect(policy.current.epoch, entry['policyEpoch']);
        });
      }
    });
  }

  test('every entry not played is listed, and every listed one exists', () {
    final entries = [
      for (final file in [base, flows]) ...[
        ..._objects(file['mustFail']),
        ..._objects(file['goesOn'] ?? const []),
      ],
    ];
    final notPlayed = {
      for (final entry in entries)
        if (entry['receiver'] != 'dialer') entry['name'] as String,
      ...[
        'need-bundle-after-traffic-at-dialer',
        'second-need-bundle-at-dialer',
      ],
    };
    expect(_notForTheApp.keys.toSet(), notPlayed);
    for (final MapEntry(key: name, value: reason) in _notForTheApp.entries) {
      final receiver = entries.singleWhere(
        (e) => e['name'] == name,
      )['receiver'];
      expect(reason == _forTheAccepting, receiver == 'acceptor', reason: name);
    }
  });
}
