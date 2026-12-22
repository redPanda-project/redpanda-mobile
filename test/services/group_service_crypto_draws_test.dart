// Pins what `GroupService` draws from the crypto core's random source and
// what it persists from those draws (T189 / MS-CA phase 1).
//
// The service used to call `CryptoUtils.randomBytes(32)`,
// `generateSigningKeypair()` and `generateEncryptionKeypair()`; each of them
// took 32 bytes from the one random source, in that order. It now draws
// through the ports. Order, sizes and the persisted bytes must be the same:
// the group id is the first draw, the Ed25519 seed the next, the X25519
// private key the one after, both stored exactly as drawn.
//
// The expected public keys below were computed with the pre-port code
// (`CryptoUtils.signingKeypairFromSeed` / `encryptionKeypairFromSeed`) from
// the stream of `Random(40489)`.
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda_light_client/crypto_testing.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

const int _seed = 40489;

/// `Random(seed)` drawn byte by byte (as the production source draws from
/// `Random.secure()`), recording every draw.
final class _RecordingSeededRandom implements RandomSource {
  _RecordingSeededRandom(int seed) : _random = Random(seed);

  final Random _random;
  final List<Uint8List> draws = [];

  @override
  Uint8List bytes(int count) {
    final out = Uint8List.fromList(
      List<int>.generate(count, (_) => _random.nextInt(256)),
    );
    draws.add(Uint8List.fromList(out));
    return out;
  }
}

void main() {
  late AppDatabase db;
  late FakeRedPandaClient client;
  late GroupRepository groups;
  late GroupService service;
  late _RecordingSeededRandom random;

  /// The first [count] 32-byte blocks of the stream, as hex.
  List<String> streamBlocks(int count) {
    final stream = Random(_seed);
    return [
      for (var i = 0; i < count; i++)
        HEX.encode(List<int>.generate(32, (_) => stream.nextInt(256))),
    ];
  }

  setUp(() async {
    db = createTestDatabase();
    client = FakeRedPandaClient();
    // A mailbox key from a fixed seed: the registration must not draw from
    // the source under observation.
    final ohKeypair = await OHKeypair.fromPrivateKeyBytes(
      Uint8List.fromList(List.filled(32, 5)),
    );
    client.ohRegistrationFactory = (channelId) async => OHRegistration(
      ohId: List.filled(20, 7),
      keypair: ohKeypair,
      expiresAtMs: DateTime.now()
          .add(const Duration(days: 7))
          .millisecondsSinceEpoch,
      channelId: channelId,
      serverEndpoint: 'localhost:59558',
    );
    groups = GroupRepository(db);
    service = GroupService(client, groups, OutboundHandleRepository(db));
    service.start();

    random = _RecordingSeededRandom(_seed);
    overrideCryptoForTesting(CryptoRoot.standard(random: random));
  });

  tearDown(() async {
    resetCryptoForTesting();
    await service.stop();
    await client.disconnect();
    await db.close();
  });

  test('the stream of the seed is the one the literals were computed '
      'from', () {
    expect(streamBlocks(3), [
      'a7fb688c116a3f60ac4a2ba930ae957b828b5b80fa6734609019a202568ab091',
      'e500213da7614c475f31f17e8925e6a93dab22ebcf355149f6ede50175980887',
      '3fadae9586b61cf6818857ae9dffe7d111d7d3917b0a697de8063207ea0a18e7',
    ]);
  });

  test('createGroup draws 32 (group id), 32 (Ed25519 seed), 32 (X25519 '
      'private key) and persists exactly those bytes', () async {
    final groupId = await service.createGroup('Runde', const []);

    expect([for (final draw in random.draws) draw.length], [32, 32, 32]);
    final [idDraw, seedDraw, x25519Draw] = streamBlocks(3);
    const memberId =
        'd585dc15868703458aad2fdc4d6746b45dc3e8d296d68a4de94ae6a23540c88b';
    const x25519Public =
        '2f3eafb86df31c22ec0f74a96d2d2b517a716e026ea84687ddfdb4b7eb1d2f69';

    expect(groupId, idDraw);
    final row = (await groups.getGroup(groupId))!;
    expect(row.mySignSeed, seedDraw, reason: 'the seed as drawn');
    expect(row.myX25519Priv, x25519Draw, reason: 'the key as drawn');
    expect(row.myMemberId, memberId);
    final member = (await groups.getMembers(groupId)).single;
    expect(member.memberId, memberId);
    expect(member.x25519Pub, x25519Public);

    // The same bytes reach the network client.
    final registration = client.registeredGroups.single;
    expect(registration.groupId, idDraw);
    expect(registration.myMemberIdHex, memberId);
    expect(HEX.encode(registration.mySignSeed), seedDraw);
    expect(HEX.encode(registration.myX25519Priv), x25519Draw);
    expect(registration.members.single.x25519PubHex, x25519Public);
    expect(client.rotations.single.members.single.memberIdHex, memberId);
  });

  test('acceptInvite draws 32 (Ed25519 seed), 32 (X25519 private key) and '
      'persists exactly those bytes', () async {
    final groupId = 'a' * 64;
    await groups.insertInvite(
      groupId: groupId,
      groupName: 'Runde',
      adminMemberId: 'b' * 64,
      conversationId: 'chan-1',
    );

    await service.acceptInvite(groupId);

    expect([for (final draw in random.draws) draw.length], [32, 32]);
    final [seedDraw, x25519Draw] = streamBlocks(2);
    const memberId =
        '14ad8b3b196d3504bbe114fac1b512ef9b615552f840bb231595aa44c236b51a';
    const x25519Public =
        '57329b58e13ca229f56a48d04a967feeb0f5e001946936f966af4c59d9aaa832';

    final row = (await groups.getGroup(groupId))!;
    expect(row.mySignSeed, seedDraw, reason: 'the seed as drawn');
    expect(row.myX25519Priv, x25519Draw, reason: 'the key as drawn');
    expect(row.myMemberId, memberId);
    final me = (await groups.getMembers(
      groupId,
    )).singleWhere((m) => m.memberId == memberId);
    expect(me.x25519Pub, x25519Public);

    final registration = client.registeredGroups.single;
    expect(registration.myMemberIdHex, memberId);
    expect(HEX.encode(registration.mySignSeed), seedDraw);
    expect(HEX.encode(registration.myX25519Priv), x25519Draw);

    // The JoinAccept carries the same identity.
    final accept = GroupHandshake.decode(
      client.sentHandshakes.single.handshake,
    );
    expect(accept.acceptMemberIdHex, memberId);
    expect(accept.acceptX25519PubHex, x25519Public);
  });
}
