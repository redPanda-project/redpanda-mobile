// Golden test of the key material the app generates and persists — T189 /
// MS-CA phase 1. `GroupService.createGroup` and `GroupService.acceptInvite`
// are the only places of the app that generate keys: a group id, an Ed25519
// sign seed and an X25519 private key, stored as hex in the group row and
// handed to the light client. This test pins the form of what reaches
// persistence, so the rows stay readable (and identical in form) while the
// light client's cryptography moves behind ports. It must stay unchanged and
// green through that refactoring.
//
// It names no key-generation API: everything is read back from the database
// row, from the registration handed to the client and from the handshake
// that went out. The expectations are derived through light-client entry
// points whose bytes the light client's own golden tests pin against an
// independent reference (`packages/redpanda_light_client/test/golden`):
// `OHKeypair.fromPrivateKeyBytes` for "Ed25519 verify key of a seed" and
// `GroupCryptoSession.seal` / `unseal` for "this X25519 private key belongs
// to that public key". (`package:cryptography` is not a dependency of the
// app, so it cannot be imported here.)
//
// The checks on random values fail on correct code with a probability below
// 2^-64 — see the comments at each check.
//
// Like the light client's golden tests this file imports nothing from
// `test/helpers`: the in-memory database and the stand-in for the light
// client are below, cut down to what `createGroup` / `acceptInvite` use, so
// a change to the shared test helpers cannot change what this test checks.
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:sqlite3/open.dart';

/// An in-memory [AppDatabase]. On Linux the sqlite3 package only tries
/// `libsqlite3.so`, which needs the dev package; fall back to the runtime
/// library.
AppDatabase _openDatabase() {
  if (Platform.isLinux) {
    open.overrideFor(OperatingSystem.linux, () {
      try {
        return DynamicLibrary.open('libsqlite3.so');
      } on ArgumentError {
        return DynamicLibrary.open('libsqlite3.so.0');
      }
    });
  }
  return AppDatabase.forTesting(NativeDatabase.memory());
}

/// The light client as far as `GroupService.createGroup` / `acceptInvite`
/// use it: it hands out a mailbox, records the group registrations and the
/// handshakes it is given, and lets the test push state updates. Every other
/// member of [RedPandaClient] fails the test if it is called.
class _RecordingClient implements RedPandaClient {
  final stateController = StreamController<StateUpdate>.broadcast();
  final List<GroupRegistration> registeredGroups = [];
  final List<({String channelId, List<int> handshake})> sentHandshakes = [];

  @override
  Stream<StateUpdate> get stateUpdates => stateController.stream;

  @override
  Future<OHRegistration> registerOutboundHandle({String? channelId}) async {
    return OHRegistration(
      ohId: List.filled(20, 7),
      keypair: await OHKeypair.generate(),
      expiresAtMs: DateTime.now()
          .add(const Duration(days: 7))
          .millisecondsSinceEpoch,
      channelId: channelId,
      serverEndpoint: 'localhost:59558',
    );
  }

  @override
  void registerGroup(GroupRegistration registration) {
    registeredGroups.add(registration);
  }

  @override
  Future<void> rotateGroupKey(
    String groupId, {
    required List<GroupMemberInfo> members,
    String? label,
  }) async {}

  @override
  Future<void> sendGroupHandshake(String channelId, List<int> handshake) async {
    sentHandshakes.add((channelId: channelId, handshake: handshake));
  }

  @override
  Future<void> disconnect() => stateController.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
    'the golden test does not expect a call of ${invocation.memberName}',
  );
}

/// What one `createGroup` / `acceptInvite` call left behind.
class _GroupKeys {
  _GroupKeys({
    required this.groupId,
    required this.row,
    required this.ownMember,
    required this.registration,
  });
  final String groupId;
  final GroupChannelRow row;
  final GroupMemberRow ownMember;
  final GroupRegistration registration;

  Uint8List get signSeed => Uint8List.fromList(HEX.decode(row.mySignSeed));
  Uint8List get x25519Private =>
      Uint8List.fromList(HEX.decode(row.myX25519Priv));
}

final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');

/// RFC 7748 clamped form: low three bits and the top bit clear, bit 254 set.
bool _isClamped(List<int> key) => key[0] & 0x07 == 0 && key[31] & 0xc0 == 0x40;

void main() {
  late AppDatabase db;
  late _RecordingClient client;
  late GroupRepository groups;
  late GroupService service;

  setUp(() {
    db = _openDatabase();
    client = _RecordingClient();
    groups = GroupRepository(db);
    service = GroupService(client, groups, OutboundHandleRepository(db));
    service.start();
    // As the app does, which stores it with its batch first.
    client.stateUpdates
        .where((update) => update is GroupHandshakeEvent)
        .cast<GroupHandshakeEvent>()
        .listen(service.handleHandshake);
  });

  tearDown(() async {
    await service.stop();
    await client.disconnect();
    await db.close();
  });

  Future<_GroupKeys> keysOf(String groupId) async {
    final row = (await groups.getGroup(groupId))!;
    final members = await groups.getMembers(groupId);
    return _GroupKeys(
      groupId: groupId,
      row: row,
      ownMember: members.singleWhere((m) => m.memberId == row.myMemberId),
      registration: client.registeredGroups.singleWhere(
        (r) => r.groupId == groupId,
      ),
    );
  }

  /// The form of one identity as persisted and as handed to the client.
  Future<void> expectPersistedForm(_GroupKeys keys) async {
    final row = keys.row;
    // Hex, lower case; 32 bytes each — the seed is the 32-byte Ed25519 seed
    // (not a 64-byte seed ‖ public key), the X25519 key the 32-byte scalar.
    expect(row.mySignSeed, matches(_hex64), reason: 'sign seed');
    expect(row.myX25519Priv, matches(_hex64), reason: 'X25519 private key');
    expect(row.myMemberId, matches(_hex64), reason: 'member id');
    expect(keys.ownMember.x25519Pub, matches(_hex64), reason: 'X25519 key');

    // The member id is the Ed25519 verify key of the stored seed.
    final signer = await OHKeypair.fromPrivateKeyBytes(keys.signSeed);
    expect(row.myMemberId, HEX.encode(signer.publicKeyBytes));

    // The stored X25519 private key opens what is sealed to the stored
    // public key.
    //
    // This check is CIRCULAR: product code is on both sides (`seal` derives
    // the shared secret from the public key, `unseal` from the private key,
    // through the same X25519 implementation). It shows that the two stored
    // halves fit each other under the light client's X25519 — not that this
    // X25519 is the right function. That is pinned independently by the
    // light client's golden tests, which open `seal`'s output and seal
    // `unseal`'s input with the reference implementation
    // (`group_e2e_golden_test.dart`, group "sealed control v6", and
    // `group_rotation_golden_test.dart`). The same holds for the member id
    // above (`OHKeypair` on both sides; pinned against the reference by
    // `mailbox_auth_golden_test.dart`).
    final probe = Uint8List.fromList(List.generate(48, (i) => 0x30 + i));
    final box = await GroupCryptoSession.seal(
      probe,
      memberX25519Pub: HEX.decode(keys.ownMember.x25519Pub),
      groupId: keys.groupId,
    );
    expect(
      await GroupCryptoSession.unseal(
        box,
        myX25519Priv: keys.x25519Private,
        groupId: keys.groupId,
      ),
      probe,
    );

    // Two keys, not one used twice.
    expect(row.myX25519Priv, isNot(row.mySignSeed));
    expect(keys.ownMember.x25519Pub, isNot(row.myMemberId));

    // The client is handed exactly what was persisted.
    final registration = keys.registration;
    expect(registration.myMemberIdHex, row.myMemberId);
    expect(HEX.encode(registration.mySignSeed), row.mySignSeed);
    expect(HEX.encode(registration.myX25519Priv), row.myX25519Priv);
    final registeredSelf = registration.members.singleWhere(
      (m) => m.memberIdHex == row.myMemberId,
    );
    expect(registeredSelf.x25519PubHex, keys.ownMember.x25519Pub);
  }

  /// The keys of [all] (at least 13 identities, generated independently)
  /// are fresh random draws, stored as drawn.
  void expectFreshDraws(List<_GroupKeys> all) {
    expect(all.length, greaterThanOrEqualTo(13));
    // 32 random bytes each: two of them are equal with probability 2^-256.
    final secrets = [
      for (final keys in all) ...[keys.row.mySignSeed, keys.row.myX25519Priv],
    ];
    expect(secrets.toSet(), hasLength(secrets.length), reason: 'keys repeat');
    for (final secret in secrets) {
      // Not a filler such as 32 zero bytes (random: probability 2^-248).
      expect(HEX.decode(secret).toSet().length, greaterThan(1));
    }
    // The X25519 private key is persisted as the 32 bytes that were drawn,
    // not in clamped form. One random key in 32 is clamped by chance; all of
    // 13 or more are with probability 2^-65 or less.
    expect(
      all.every((keys) => _isClamped(keys.x25519Private)),
      isFalse,
      reason:
          'every stored X25519 private key is clamped — the row no longer '
          'holds the key as drawn',
    );
  }

  test('createGroup persists a random 32-byte group id, a 32-byte Ed25519 '
      'seed with its verify key as member id, and a 32-byte X25519 private '
      'key as drawn', () async {
    final all = <_GroupKeys>[];
    for (var i = 0; i < 16; i++) {
      final groupId = await service.createGroup('Runde $i', const []);
      expect(groupId, matches(_hex64), reason: 'group id');
      final keys = await keysOf(groupId);
      expect(keys.row.isAdmin, isTrue);
      await expectPersistedForm(keys);
      all.add(keys);
    }
    // Group ids are 32 random bytes: distinct, no filler, and none of them a
    // key of the group.
    final ids = [for (final keys in all) keys.groupId];
    expect(ids.toSet(), hasLength(ids.length));
    for (final keys in all) {
      expect(HEX.decode(keys.groupId).toSet().length, greaterThan(1));
      expect(keys.groupId, isNot(keys.row.mySignSeed));
      expect(keys.groupId, isNot(keys.row.myX25519Priv));
      expect(keys.groupId, isNot(keys.row.myMemberId));
    }
    expectFreshDraws(all);
  });

  test('acceptInvite persists a 32-byte Ed25519 seed with its verify key as '
      'member id and a 32-byte X25519 private key as drawn, and announces '
      'the public halves', () async {
    final all = <_GroupKeys>[];
    for (var i = 0; i < 16; i++) {
      final groupId = HEX.encode(List.filled(32, 0xa0 + i));
      client.stateController.add(
        GroupHandshakeEvent(
          channelId: 'chan-$i',
          isProposal: true,
          groupIdHex: groupId,
          groupName: 'Runde $i',
          adminMemberIdHex: 'b' * 64,
        ),
      );
      await pumpEventQueue();
      client.sentHandshakes.clear();
      await service.acceptInvite(groupId);

      final keys = await keysOf(groupId);
      expect(keys.row.isAdmin, isFalse);
      await expectPersistedForm(keys);
      // The JoinAccept carries the public halves of exactly these keys.
      final accept = GroupHandshake.decode(
        client.sentHandshakes.single.handshake,
      );
      expect(accept.acceptMemberIdHex, keys.row.myMemberId);
      expect(accept.acceptX25519PubHex, keys.ownMember.x25519Pub);
      all.add(keys);
    }
    expectFreshDraws(all);
  });
}
