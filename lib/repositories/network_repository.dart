import 'package:flutter/foundation.dart' show mapEquals, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/shared/providers.dart';

/// Read side of the network page.
class NetworkRepository {
  final AppDatabase _db;
  final OutboundHandleRepository _handles;

  NetworkRepository(this._db, this._handles);

  /// Walks the delivered rows of the status index from the newest and stops at
  /// the first own message.
  @visibleForTesting
  static const String lastDeliveredQuery =
      'SELECT timestamp FROM messages WHERE status = ${MessageStatus.delivered} '
      'AND direction = ${MessageDirection.outgoing} '
      'AND type ${MessageType.fromPersonSql} ORDER BY id DESC LIMIT 1';

  /// The time of the newest written own message the recipient has.
  Stream<DateTime?> watchLastDelivered() => _db
      .customSelect(lastDeliveredQuery, readsFrom: {_db.messages})
      .watchSingleOrNull()
      .map((row) => row?.read<DateTime>('timestamp'));

  /// The addresses of the nodes which hold a mailbox of this device, each
  /// with the time until which it does. Who reads it leaves out the past ones.
  Stream<Map<String, DateTime>> watchMailboxExpiries() => _db
      .select(_db.outboundHandles)
      .watch()
      .asyncMap((rows) async {
        final expiries = <String, DateTime>{};
        for (final row in rows) {
          if (await _handles.firstOfRunningProtocol([row]) == null) continue;
          final known = expiries[row.serverEndpoint];
          if (known == null || row.expiresAt.isAfter(known)) {
            expiries[row.serverEndpoint] = row.expiresAt;
          }
        }
        return expiries;
      })
      .distinct(mapEquals);
}

final networkRepositoryProvider = Provider<NetworkRepository>(
  (ref) => NetworkRepository(
    ref.watch(dbProvider),
    ref.watch(outboundHandleRepositoryProvider),
  ),
);

final lastDeliveredProvider = StreamProvider<DateTime?>(
  (ref) => ref.watch(networkRepositoryProvider).watchLastDelivered(),
);

final mailboxExpiriesProvider = StreamProvider<Map<String, DateTime>>(
  (ref) => ref.watch(networkRepositoryProvider).watchMailboxExpiries(),
);
