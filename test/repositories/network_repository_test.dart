import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/repositories/network_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';

import '../helpers/test_database.dart';

void main() {
  late AppDatabase db;
  late NetworkRepository repository;

  setUp(() {
    db = createTestDatabase();
    repository = NetworkRepository(db, OutboundHandleRepository(db));
  });

  tearDown(() => db.close());

  Future<void> message(int minute, int status, {int? direction}) => db
      .into(db.messages)
      .insert(
        MessagesCompanion.insert(
          conversationId: 'c',
          content: 'x',
          timestamp: DateTime(2026, 1, 1, 8, minute),
          status: status,
          type: 0,
          direction: Value(direction ?? MessageDirection.outgoing),
        ),
      );

  test('the last delivered own message, by its own time', () async {
    await db.customStatement('PRAGMA foreign_keys = OFF');
    expect(await repository.watchLastDelivered().first, isNull);
    await message(1, MessageStatus.delivered);
    await message(2, MessageStatus.delivered);
    await message(3, MessageStatus.routed);
    await message(4, MessageStatus.received, direction: 1);
    expect(
      await repository.watchLastDelivered().first,
      DateTime(2026, 1, 1, 8, 2),
    );
  });

  test('a delivered picture message counts as well', () async {
    await db.customStatement('PRAGMA foreign_keys = OFF');
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: 'c',
            content: '',
            timestamp: DateTime(2026, 1, 1, 9),
            status: MessageStatus.delivered,
            type: MessageType.picture,
          ),
        );
    expect(
      await repository.watchLastDelivered().first,
      DateTime(2026, 1, 1, 9),
    );
  });

  test('it is looked up in the status index, without sorting', () async {
    final plan = await db
        .customSelect(
          'EXPLAIN QUERY PLAN ${NetworkRepository.lastDeliveredQuery}',
        )
        .get();
    final detail = plan.map((row) => row.read<String>('detail')).join('\n');
    expect(detail, contains('idx_messages_status'));
    expect(detail, isNot(contains('TEMP B-TREE')));
  });

  test('the mailbox nodes, each with its latest expiry', () async {
    final early = DateTime(2030);
    final late = DateTime(2031);
    Future<void> handle(String id, String address, DateTime until) => db
        .into(db.outboundHandles)
        .insert(
          OutboundHandlesCompanion.insert(
            ohId: id,
            keypairBytes: Uint8List.fromList(List.filled(32, 1)),
            serverEndpoint: address,
            expiresAt: until,
          ),
        );
    await handle('a', 'x:1', late);
    await handle('b', 'x:1', early);
    await handle('c', 'y:1', early);
    expect(await repository.watchMailboxExpiries().first, {
      'x:1': late,
      'y:1': early,
    });
  });
}
