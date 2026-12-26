import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/test_database.dart';

void main() {
  test('a late state of a group that was left restores nothing', () async {
    final db = createTestDatabase();
    addTearDown(db.close);
    final groups = GroupRepository(db);
    final groupId = 'a1' * 32;

    await groups.applyStateUpdate(
      GroupStateUpdate(
        groupId: groupId,
        label: 'Runde',
        keyEpoch: 2,
        members: [
          GroupMemberInfo(
            memberIdHex: '01' * 32,
            displayName: 'Admin',
            ohId: List.filled(20, 1),
            ohEndpoint: 'localhost:59600',
            x25519PubHex: 'd' * 64,
            role: GroupMemberInfo.roleAdmin,
          ),
        ],
        cryptoStateJson: '{"v":1}',
        pendingItems: [
          [1, 2, 3],
        ],
        pendingRotations: const {},
      ),
    );

    expect(await groups.getGroup(groupId), isNull);
    expect(await groups.getMembers(groupId), isEmpty);
    expect(await db.select(db.groupPendingItems).get(), isEmpty);
  });
}
