import 'dart:convert';
import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_control.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';

import '../golden/support/reference_crypto.dart'
    show refEd25519Sign, refGcmSeal, refHkdf;

/// One in-memory group member for the tests: identity keys plus a crypto
/// session, all sharing the same epoch secret.
class _Member {
  final CryptoKeyPair signKeys;
  final CryptoKeyPair x25519Keys;
  final GroupCryptoSession session;

  _Member(this.signKeys, this.x25519Keys, this.session);

  String get memberIdHex => HEX.encode(signKeys.publicKey.bytes);

  static Future<_Member> create(String groupId) async {
    return _Member(
      await crypto.signatures.signer.generateKeyPair(),
      await crypto.e2e.dh.generateKeyPair(),
      GroupCryptoSession.empty(groupId),
    );
  }
}

Future<List<_Member>> _groupOf(
  String groupId,
  int size, {
  int epoch = 1,
  List<int>? secret,
}) async {
  final members = [
    for (var i = 0; i < size; i++) await _Member.create(groupId),
  ];
  final ids = [for (final m in members) m.memberIdHex];
  final epochSecret = secret ?? crypto.random.bytes(32);
  for (final member in members) {
    await member.session.installEpoch(epoch, epochSecret, ids);
  }
  return members;
}

void main() {
  const groupId =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

  group('GroupCryptoSession v5 envelope', () {
    test('round-trips between members and authenticates the sender', () async {
      final members = await _groupOf(groupId, 3);
      final alice = members[0];

      final payload = await alice.session.encrypt(
        utf8.encode('hello group'),
        myMemberIdHex: alice.memberIdHex,
        mySignSeed: alice.signKeys.privateKey.bytes,
      );
      expect(payload[0], GroupCryptoSession.versionGroupMessage);
      expect(
        payload.length,
        utf8.encode('hello group').length + GroupCryptoSession.envelopeOverhead,
      );

      for (final receiver in members.skip(1)) {
        // Each member decrypts an own copy — same ciphertext for everyone.
        final result = await receiver.session.decrypt(payload);
        expect(utf8.decode(result.plaintext), 'hello group');
        expect(result.senderMemberIdHex, alice.memberIdHex);
        expect(result.epoch, 1);
      }
    });

    test('rejects a replayed counter', () async {
      final members = await _groupOf(groupId, 2);
      final payload = await members[0].session.encrypt(
        utf8.encode('once'),
        myMemberIdHex: members[0].memberIdHex,
        mySignSeed: members[0].signKeys.privateKey.bytes,
      );
      await members[1].session.decrypt(payload);
      expect(
        () => members[1].session.decrypt(payload),
        throwsA(isA<GroupCryptoException>()),
      );
    });

    test('serves out-of-order messages from the skipped-key store', () async {
      final members = await _groupOf(groupId, 2);
      final alice = members[0];
      final bob = members[1];

      final first = await alice.session.encrypt(
        utf8.encode('first'),
        myMemberIdHex: alice.memberIdHex,
        mySignSeed: alice.signKeys.privateKey.bytes,
      );
      final second = await alice.session.encrypt(
        utf8.encode('second'),
        myMemberIdHex: alice.memberIdHex,
        mySignSeed: alice.signKeys.privateKey.bytes,
      );

      final outOfOrder = await bob.session.decrypt(second);
      expect(utf8.decode(outOfOrder.plaintext), 'second');
      final late = await bob.session.decrypt(first);
      expect(utf8.decode(late.plaintext), 'first');
    });

    test('rejects a forged sender signature', () async {
      final members = await _groupOf(groupId, 3);
      final alice = members[0];
      final mallory = members[2];

      // Mallory tries to speak as Alice: she knows every key derived from
      // the epoch secret (including Alice's chain) but not Alice's signing
      // seed, so she signs with her own.
      final aliceId = Uint8List.fromList(HEX.decode(alice.memberIdHex));
      final forged = await _forgeAs(
        groupId,
        members,
        senderId: aliceId,
        signSeed: mallory.signKeys.privateKey.bytes,
      );
      expect(
        () => members[1].session.decrypt(forged),
        throwsA(isA<GroupCryptoException>()),
      );
    });

    test('rejects senders without a chain (not a member)', () async {
      final members = await _groupOf(groupId, 2);
      final outsider = await _Member.create(groupId);

      final outsiderId = Uint8List.fromList(HEX.decode(outsider.memberIdHex));
      final forged = await _forgeAs(
        groupId,
        members,
        senderId: outsiderId,
        signSeed: outsider.signKeys.privateKey.bytes,
      );
      expect(
        () => members[1].session.decrypt(forged),
        throwsA(isA<GroupCryptoException>()),
      );
    });

    test('throws GroupUnknownEpochException for a future epoch', () async {
      final members = await _groupOf(groupId, 2);
      final ids = [for (final m in members) m.memberIdHex];

      // Sender rotates to epoch 2, receiver has not.
      await members[0].session.installEpoch(2, crypto.random.bytes(32), ids);
      final payload = await members[0].session.encrypt(
        utf8.encode('future'),
        myMemberIdHex: members[0].memberIdHex,
        mySignSeed: members[0].signKeys.privateKey.bytes,
      );
      expect(
        () => members[1].session.decrypt(payload),
        throwsA(isA<GroupUnknownEpochException>()),
      );
    });

    test(
      'decrypts a late message of an archived epoch after rotation',
      () async {
        final members = await _groupOf(groupId, 2);
        final ids = [for (final m in members) m.memberIdHex];

        final lateMessage = await members[0].session.encrypt(
          utf8.encode('late from epoch 1'),
          myMemberIdHex: members[0].memberIdHex,
          mySignSeed: members[0].signKeys.privateKey.bytes,
        );

        // Both rotate to epoch 2, then the epoch-1 message arrives.
        final secret2 = crypto.random.bytes(32);
        await members[0].session.installEpoch(2, secret2, ids);
        await members[1].session.installEpoch(2, secret2, ids);

        final result = await members[1].session.decrypt(lateMessage);
        expect(utf8.decode(result.plaintext), 'late from epoch 1');
        expect(result.epoch, 1);
      },
    );

    test('a member removed at rotation cannot read the new epoch', () async {
      final members = await _groupOf(groupId, 3);
      final ids = [for (final m in members) m.memberIdHex];
      final removed = members[2];

      // Rotate epoch 2 without the removed member; it never receives the
      // secret, so its session stays at epoch 1.
      final remainingIds = ids.sublist(0, 2);
      final secret2 = crypto.random.bytes(32);
      await members[0].session.installEpoch(2, secret2, remainingIds);
      await members[1].session.installEpoch(2, secret2, remainingIds);

      final payload = await members[0].session.encrypt(
        utf8.encode('secret meeting'),
        myMemberIdHex: members[0].memberIdHex,
        mySignSeed: members[0].signKeys.privateKey.bytes,
      );
      expect(
        () => removed.session.decrypt(payload),
        throwsA(isA<GroupUnknownEpochException>()),
      );
      final result = await members[1].session.decrypt(payload);
      expect(utf8.decode(result.plaintext), 'secret meeting');
    });

    test('stale rotations are ignored', () async {
      final members = await _groupOf(groupId, 2, epoch: 3);
      final installed = await members[0].session.installEpoch(
        2,
        crypto.random.bytes(32),
        [for (final m in members) m.memberIdHex],
      );
      expect(installed, false);
      expect(members[0].session.epoch, 3);
    });

    test('state survives JSON round-trip', () async {
      final members = await _groupOf(groupId, 2);
      final alice = members[0];
      final bob = members[1];

      final first = await alice.session.encrypt(
        utf8.encode('before persist'),
        myMemberIdHex: alice.memberIdHex,
        mySignSeed: alice.signKeys.privateKey.bytes,
      );
      await bob.session.decrypt(first);

      final restored = GroupCryptoSession.fromJson(
        groupId,
        bob.session.toJson(),
      );
      final second = await alice.session.encrypt(
        utf8.encode('after persist'),
        myMemberIdHex: alice.memberIdHex,
        mySignSeed: alice.signKeys.privateKey.bytes,
      );
      final result = await restored.decrypt(second);
      expect(utf8.decode(result.plaintext), 'after persist');

      // The replay protection survives too.
      expect(
        () => restored.decrypt(first),
        throwsA(isA<GroupCryptoException>()),
      );
    });

    test('fromJson normalizes malformed input to FormatException', () {
      expect(
        () => GroupCryptoSession.fromJson(groupId, '{"v":1}'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => GroupCryptoSession.fromJson(groupId, 'not json'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('GroupCryptoSession keys per record', () {
    final secretA = List<int>.filled(32, 0xA1);
    final secretB = List<int>.filled(32, 0xB2);

    /// Two members in epoch 1, both holding the records `a` and `b` of
    /// epoch 2.
    Future<List<_Member>> forked() async {
      final members = await _groupOf(groupId, 2);
      final ids = [for (final m in members) m.memberIdHex];
      for (final m in members) {
        expect(await m.session.addKeys('a', 2, secretA, ids), 'a');
        expect(await m.session.addKeys('b', 2, secretB, ids), 'b');
      }
      return members;
    }

    Future<Uint8List> send(_Member m, [String text = 'x']) => m.session.encrypt(
      utf8.encode(text),
      myMemberIdHex: m.memberIdHex,
      mySignSeed: m.signKeys.privateKey.bytes,
    );

    test('two records of one epoch are both readable', () async {
      final [alice, bob] = await forked();
      expect(alice.session.epoch, 1);

      expect(await alice.session.switchTo('a'), isTrue);
      final underA = await send(alice, 'a');
      expect(await alice.session.switchTo('b'), isTrue);
      final underB = await send(alice, 'b');

      final readB = await bob.session.decrypt(underB);
      expect(utf8.decode(readB.plaintext), 'b');
      expect((readB.recordId, readB.epoch), ('b', 2));
      expect(await bob.session.switchTo('a'), isTrue);
      final readA = await bob.session.decrypt(underA);
      expect((readA.recordId, readA.epoch), ('a', 2));
      expect(bob.session.epoch, 2);
    });

    test('coming back to a record continues its counters', () async {
      final [alice, bob] = await forked();
      await alice.session.switchTo('a');
      expect((await bob.session.decrypt(await send(alice))).counter, 0);
      await alice.session.switchTo('b');
      expect((await bob.session.decrypt(await send(alice))).counter, 0);

      // Stored and read in between.
      final restored = GroupCryptoSession.fromJson(
        groupId,
        alice.session.toJson(),
      );
      expect(restored.toJson(), alice.session.toJson());
      final again = _Member(alice.signKeys, alice.x25519Keys, restored);
      expect(await restored.addKeys('a', 2, secretA, [alice.memberIdHex]), 'a');
      expect(await restored.switchTo('a'), isTrue);
      final read = await bob.session.decrypt(await send(again));
      expect((read.recordId, read.counter), ('a', 1));

      // The record of installEpoch is named after its epoch.
      expect(await restored.switchTo('base:1'), isTrue);
      expect(restored.epoch, 1);
      expect((await bob.session.decrypt(await send(again))).recordId, 'base:1');
      expect(await restored.switchTo('none'), isFalse);
      expect(restored.epoch, 1);
    });

    test('the same keys under another record id are not held twice', () async {
      final [alice, bob] = await _groupOf(groupId, 2);
      final ids = [alice.memberIdHex, bob.memberIdHex];
      for (final m in [alice, bob]) {
        await m.session.installEpoch(2, secretA, ids);
      }
      final read = await send(alice);
      final late = await send(alice);
      await bob.session.decrypt(read);
      final before = bob.session.toJson();

      expect(await bob.session.addKeys('a', 2, secretA, ids), 'base:2');
      expect(bob.session.toJson(), before);
      await bob.session.installEpoch(3, secretB, ids);
      expect(await bob.session.addKeys('a', 2, secretA, ids), 'base:2');

      await expectLater(
        bob.session.decrypt(read),
        throwsA(isA<GroupCryptoException>()),
      );
      expect((await bob.session.decrypt(late)).counter, 1);
      expect(await bob.session.switchTo('a'), isFalse);
    });

    test('dropped keys are gone from the stored state', () async {
      final [alice, bob] = await forked();
      await alice.session.switchTo('b');
      final underB = await send(alice);
      await bob.session.switchTo('a');
      expect(bob.session.toJson(), contains('"b":{"e":2'));

      // The current record stays.
      await bob.session.dropKeys(['b', 'a']);

      final state = jsonDecode(bob.session.toJson()) as Map<String, dynamic>;
      expect((state['archive'] as Map).keys, ['1']);
      expect(state['id'], 'a');
      await expectLater(
        bob.session.decrypt(underB, siblingPossible: true),
        throwsA(isA<GroupUnknownEpochException>()),
      );
    });

    test('a message that no record of its epoch opens waits', () async {
      final [alice, bob] = await forked();
      final ids = [alice.memberIdHex, bob.memberIdHex];
      for (final m in [alice, bob]) {
        await m.session.dropKeys(['b']);
      }
      await alice.session.addKeys('c', 2, secretB, ids);
      await alice.session.switchTo('c');
      final underC = await send(alice);

      // One record of the epoch: the error of the cipher.
      await expectLater(
        bob.session.decrypt(underC),
        throwsA(isA<AeadAuthenticationException>()),
      );
      // The caller expects another one.
      await expectLater(
        bob.session.decrypt(underC, siblingPossible: true),
        throwsA(isA<GroupUnknownEpochException>()),
      );
      // Two records of the epoch.
      await bob.session.addKeys('d', 2, List<int>.filled(32, 0xD4), ids);
      await expectLater(
        bob.session.decrypt(underC),
        throwsA(isA<GroupUnknownEpochException>()),
      );
      await bob.session.addKeys('c', 2, secretB, ids);
      expect((await bob.session.decrypt(underC)).recordId, 'c');
    });

    test('a state stored before records is read', () async {
      // Written by the session that knew epochs only: the second of two
      // members in epoch 2 after one message of its own, with epoch 1 kept.
      // Of the first member's messages it has read one of epoch 1 (`read`);
      // the one before it, the one after it and one of epoch 2 are unread.
      const alice =
          '3b5d95ed7dff2bd6e977691ba3d220905c8240008fba43ff608da198f6b7eb9c';
      const bob =
          '6c6d16cde949d4cfc5c65c1208a9c525be7d5dbf74993076b493462480604a8a';
      final bobSeed = HEX.decode(
        'b65c9436c6c9694191e7763a72c7795f2b4e8be755ad3527605fae8c14bc4566',
      );
      const state =
          '{"v":1,"epoch":2,"ko":"473eac9ef8cb359680b7ea229b1e33b9aa468eae1306b31'
          'b9ce4adb3ee9cfbf9","chains":{"3b5d95ed7dff2bd6e977691ba3d220905c824000'
          '8fba43ff608da198f6b7eb9c":{"ck":"0a5224252e0b83bcfec28da1ebd9c402d5fce'
          '1a118ee5766ddf3f77663f8b88a","n":0,"skipped":[]},"6c6d16cde949d4cfc5c6'
          '5c1208a9c525be7d5dbf74993076b493462480604a8a":{"ck":"50611e8d3ad4e8cda'
          '5293aa58b36f82cef664bfa20a7ae1084582522e3b2bc8c","n":1,"skipped":[]}},'
          '"archive":{"1":{"ko":"5a05aa24252a10a773c247f5672c6c2763f3833b0919b9d4'
          'a2a5916a241bc177","chains":{"3b5d95ed7dff2bd6e977691ba3d220905c8240008'
          'fba43ff608da198f6b7eb9c":{"ck":"b29d2220168ee60da80866718e53d844705d85'
          '4b464dc4ba47c0ecab2444ba2f","n":2,"skipped":[{"n":0,"mk":"4956657b4789'
          '09fd5c2829e3429517e7952d32edf51e20e47f793683974532c2","ts":17985395269'
          '53}]},"6c6d16cde949d4cfc5c65c1208a9c525be7d5dbf74993076b493462480604a8'
          'a":{"ck":"adb98fb30b2b5216e9f62fdd7ec21db8d18950f9acde79c22e04a09545cc'
          '78f0","n":0,"skipped":[]}},"ts":1798539526960}}}';
      final skipped = HEX.decode(
        '05000000016a22059ff9730395b5d4506bea393047fe9c3ade8bbcea5b61a64a76a25e'
        '8f6775085b26179eff0c71c9790dd1f6f9aafeedc2f12c87cb3ea76ef1a9f1b6806507'
        '24eb7e066a46321bad436736d4d138b06fde9b74f62b090fc9cc42c7dff3131b5a081e'
        '7468416acddce01f0c59d963fbb9d58408bb893084109f558d135f5eab5aad015c29fd'
        '5c002f2c1c84e2ddf5c804fddb08cfc69a76e38ed054b71de27afa735a76940a97',
      );
      final read = HEX.decode(
        '0500000001e6665efbb9c8d7e6e443f1928974cb7abd01f6cd348d553ed31ba50cbc79'
        '5f8070f5bb345729555887f837f4600038a2dc59d019c425e62a6e3394c75daaac16ac'
        'f3935ad1840fa4233e4ee038ce0beba775aa0f66432637cd5772e3d0897e2894c7db44'
        'edf2a5a3424e77f44b6305c7b80c50da9139e385a501a8e58cb022e61bf75cf67488cd'
        '3c6110038bb4443c8de6a1aed96c1a735d5ee6ffefbfc745840bec20faea',
      );
      final late = HEX.decode(
        '0500000001ed6dab876e764052a990a3e9dd0292759b6e462fc7e41e4829fea7719a76'
        '76c4968baeaacc5c14913ffa6e0e65a940aaab0a6b6feee8f91d7628b7b7cf8832d989'
        '0cb21d4524f8cf21fe162475ec56e8024a9afc30f451025a2cab3b1b96aec769bb6fad'
        '13b5f6d561c462761243ea8f30921806de4c61e71f95dbe73af598cb7d70b6c0a8cc66'
        '7255f8d5bd109e6d44932228b6c90c04b8a6f747cef9857f8fe28cd75784',
      );
      final current = HEX.decode(
        '0500000002ee31f8d65238f8955aabc02562758a1a79ea9a91d3156ce90abfb2247fdc'
        '2faa57c5d9ac1273dadeeaf30f6a03a86ae58c8aea65821c40f3a277b339da7923b8b7'
        '8cd2eb4e514eff707e8441a20bb56d54bc52dd81641c798f2a2273148062f2a30b1b2b'
        '72d68290c9560fd30d0581297b5879f1cc378cad1e390f1d19e96227d6abc8a1a6597d'
        '946dabe63dc1f629a7b118227901ceec7cee2d51ccf104fb5e77e83e',
      );

      final session = GroupCryptoSession.fromJson(groupId, state);
      expect(session.epoch, 2);
      expect(session.toJson(), state);
      for (final (payload, text, record) in [
        (skipped, 'skipped in 1', 'base:1'),
        (late, 'late in 1', 'base:1'),
        (current, 'current', 'base:2'),
      ]) {
        final result = await session.decrypt(payload);
        expect(utf8.decode(result.plaintext), text);
        expect((result.senderMemberIdHex, result.recordId), (alice, record));
      }
      await expectLater(
        session.decrypt(read),
        throwsA(isA<GroupCryptoException>()),
      );
      final own = await session.encrypt(
        utf8.encode('own'),
        myMemberIdHex: bob,
        mySignSeed: bobSeed,
      );
      final chains = jsonDecode(session.toJson())['chains'] as Map;
      expect((chains[bob] as Map)['n'], 2);
      expect(own.sublist(0, 5), [5, 0, 0, 0, 2]);
      expect(await session.switchTo('base:1'), isTrue);
      expect(session.epoch, 1);
    });
  });

  group('GroupCryptoSession v6 sealed control', () {
    test('round-trips for the right member and group', () async {
      final keys = await crypto.e2e.dh.generateKeyPair();
      final sealed = await GroupCryptoSession.seal(
        utf8.encode('rotation payload'),
        memberX25519Pub: keys.publicKey.bytes,
        groupId: groupId,
      );
      expect(sealed[0], GroupCryptoSession.versionSealedControl);
      final opened = await GroupCryptoSession.unseal(
        sealed,
        myX25519Priv: keys.privateKey.bytes,
        groupId: groupId,
      );
      expect(utf8.decode(opened), 'rotation payload');
    });

    test('rejects the wrong recipient key and the wrong group', () async {
      final keys = await crypto.e2e.dh.generateKeyPair();
      final other = await crypto.e2e.dh.generateKeyPair();
      final sealed = await GroupCryptoSession.seal(
        utf8.encode('secret'),
        memberX25519Pub: keys.publicKey.bytes,
        groupId: groupId,
      );
      expect(
        () => GroupCryptoSession.unseal(
          sealed,
          myX25519Priv: other.privateKey.bytes,
          groupId: groupId,
        ),
        throwsA(isA<AeadAuthenticationException>()),
      );
      expect(
        () => GroupCryptoSession.unseal(
          sealed,
          myX25519Priv: keys.privateKey.bytes,
          groupId: 'b' * 64,
        ),
        throwsA(isA<AeadAuthenticationException>()),
      );
    });
  });

  group('Group control codecs', () {
    test('KeyRotation round-trips through GroupControl', () {
      final rotation = KeyRotation(
        groupSecret: Uint8List.fromList(List.filled(32, 7)),
        keyEpoch: 4,
        members: [
          GroupMemberInfo(
            memberIdHex: 'a' * 64,
            displayName: 'Alice',
            ohId: List.filled(20, 1),
            ohEndpoint: 'localhost:59558',
            x25519PubHex: 'b' * 64,
            role: GroupMemberInfo.roleAdmin,
          ),
          const GroupMemberInfo(
            memberIdHex:
                'cc'
                'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc'
                'cc',
            displayName: 'Böb 😀',
            x25519PubHex:
                'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd'
                'dddd',
            role: GroupMemberInfo.roleMember,
          ),
        ],
        groupName: 'Test-Gruppe',
      );
      final decoded = GroupControl.decode(
        GroupControl.rotation(rotation).encode(),
      );
      final result = decoded.keyRotation!;
      expect(result.groupSecret, rotation.groupSecret);
      expect(result.keyEpoch, 4);
      expect(result.groupName, 'Test-Gruppe');
      expect(result.members.length, 2);
      expect(result.members[0], rotation.members[0]);
      expect(result.members[1].displayName, 'Böb 😀');
      expect(result.members[1].ohId, isNull);
    });

    test('GroupInfoUpdate round-trips', () {
      final decoded = GroupControl.decode(
        GroupControl.info(const GroupInfoUpdate(name: 'Neuer Name')).encode(),
      );
      expect(decoded.infoUpdate!.name, 'Neuer Name');
      expect(decoded.keyRotation, isNull);
    });

    test('GroupHandshake proposal and accept round-trip', () {
      final proposal = GroupHandshake.decode(
        GroupHandshake.proposal(
          groupIdHex: 'a' * 64,
          groupName: 'Runde',
          adminMemberIdHex: 'e' * 64,
        ).encode(),
      );
      expect(proposal.isProposal, true);
      expect(proposal.proposalGroupIdHex, 'a' * 64);
      expect(proposal.proposalGroupName, 'Runde');
      expect(proposal.proposalAdminMemberIdHex, 'e' * 64);

      final accept = GroupHandshake.decode(
        GroupHandshake.accept(
          groupIdHex: 'a' * 64,
          memberIdHex: 'b' * 64,
          x25519PubHex: 'c' * 64,
          ohId: List.filled(20, 9),
          ohEndpoint: 'localhost:59559',
        ).encode(),
      );
      expect(accept.isProposal, false);
      expect(accept.acceptGroupIdHex, 'a' * 64);
      expect(accept.acceptMemberIdHex, 'b' * 64);
      expect(accept.acceptX25519PubHex, 'c' * 64);
      expect(accept.acceptOhId, List.filled(20, 9));
      expect(accept.acceptOhEndpoint, 'localhost:59559');
    });

    test('malformed input throws FormatException', () {
      expect(
        () => GroupControl.decode([0xFF, 0xFF]),
        throwsA(isA<FormatException>()),
      );
      expect(() => GroupHandshake.decode([]), throwsA(isA<FormatException>()));
    });
  });
}

/// Builds a syntactically valid v5 envelope claiming [senderId] but signed
/// with [signSeed] — the forgery a malicious member could attempt (all
/// symmetric keys are derivable from the shared epoch secret; the Ed25519
/// seed is not).
Future<Uint8List> _forgeAs(
  String groupId,
  List<_Member> members, {
  required Uint8List senderId,
  required List<int> signSeed,
}) async {
  // Reconstruct the symmetric material exactly like the session does. We
  // reuse a fresh session sharing the same secret via JSON copy from a real
  // member — simplest path: pull the outer key and chain out of the state.
  final state = jsonDecode(members[0].session.toJson()) as Map<String, dynamic>;
  final outerKey = Uint8List.fromList(HEX.decode(state['ko'] as String));
  final chains = state['chains'] as Map<String, dynamic>;
  final chain = chains[HEX.encode(senderId)] as Map<String, dynamic>?;
  final chainKey = chain != null
      ? Uint8List.fromList(HEX.decode(chain['ck'] as String))
      : crypto.random.bytes(32);
  final counter = chain != null ? chain['n'] as int : 0;

  // The forger works with the golden tests' reference crypto
  // (`package:cryptography` directly, hand-written HKDF), not with the ports
  // the session under test uses.
  final messageKey = refHkdf(
    ikm: chainKey,
    salt: const [],
    info: 'ms08-msg-v1',
    length: 32,
  );
  final aad = BytesBuilder()
    ..add(utf8.encode(groupId))
    ..add((ByteData(4)..setUint32(0, 1)).buffer.asUint8List())
    ..add(senderId)
    ..add((ByteData(4)..setUint32(0, counter)).buffer.asUint8List());
  final aadBytes = aad.toBytes();
  final innerNonce = crypto.random.bytes(12);
  final innerCt = await refGcmSeal(
    key: messageKey,
    nonce: innerNonce,
    plaintext: utf8.encode('forged'),
    aad: aadBytes,
  );
  final signature = await refEd25519Sign(signSeed, [
    ...aadBytes,
    ...innerNonce,
    ...innerCt,
  ]);
  final inner = BytesBuilder()
    ..add(senderId)
    ..add((ByteData(4)..setUint32(0, counter)).buffer.asUint8List())
    ..add(innerNonce)
    ..add(innerCt)
    ..add(signature);
  final outerNonce = crypto.random.bytes(12);
  final outerCt = await refGcmSeal(
    key: outerKey,
    nonce: outerNonce,
    plaintext: inner.toBytes(),
    aad: utf8.encode(groupId),
  );
  final out = BytesBuilder()
    ..addByte(GroupCryptoSession.versionGroupMessage)
    ..add((ByteData(4)..setUint32(0, 1)).buffer.asUint8List())
    ..add(outerNonce)
    ..add(outerCt);
  return out.toBytes();
}
