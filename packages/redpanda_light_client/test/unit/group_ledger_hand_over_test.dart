/// Whether the only admin can still name another: measured, and the same as
/// what the change then does.
library;

import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/redpanda_light_client.dart';

Future<(GroupLedger, String)> probeGroup(int count) async {
  final sign = await crypto.signatures.signer.generateKeyPair();
  final members = <GroupMemberInfo>[];
  for (var i = 0; i < count; i++) {
    final keys = await crypto.e2e.dh.generateKeyPair();
    members.add(
      GroupMemberInfo(
        memberIdHex: HEX.encode(
          i == 0 ? sign.publicKey.bytes : crypto.random.bytes(32),
        ),
        displayName: 'Group member $i',
        ohId: List.filled(20, i + 1),
        ohEndpoint: '203.0.113.10:59558',
        x25519PubHex: HEX.encode(keys.publicKey.bytes),
        role: i == 0 ? GroupMemberInfo.roleAdmin : GroupMemberInfo.roleMember,
      ),
    );
  }
  final ledger = GroupLedger.open(
    GroupRegistration(
      groupId: 'ab' * 32,
      label: 'Runde',
      isAdmin: true,
      myMemberIdHex: members.first.memberIdHex,
      mySignSeed: sign.privateKey.bytes,
      myX25519Priv: List.filled(32, 7),
      keyEpoch: 3,
      members: members,
    ),
    nowMs: 1,
  );
  return (ledger, members[1].memberIdHex);
}

void main() {
  final budgets = RedPandaLightClient.groupBudgets(const OnionBudgets23());

  test('asking seals one box', () async {
    for (final count in [3, 14, 15]) {
      final (ledger, _) = await probeGroup(count);
      await ledger.handOverFits(() => budgets);
      expect(ledger.boxesSealed, 1, reason: '$count members');
    }
  });

  for (final (count, fits) in [(14, true), (15, false)]) {
    test('$count members: naming a second admin fits: $fits', () async {
      final (ledger, second) = await probeGroup(count);

      expect(await ledger.handOverFits(() => budgets), fits);
      ledger.request(GroupIntent.setAdmin(second, true));
      final results = await ledger.workIntents(
        budgets: () => budgets,
        nowMs: 2,
      );

      expect(
        results.single.$2,
        fits ? GroupIntentOutcome.made : GroupIntentOutcome.tooLarge,
      );
    });
  }
}
