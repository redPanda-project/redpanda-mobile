import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hex/hex.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:redpanda/database/database.dart' as db;
import 'package:redpanda/shared/providers.dart';

/// Persists our own Outbound Handle registrations (one per channel) and
/// provides the descriptor that gets embedded into the channel QR code so
/// the counterpart knows where to deposit messages for us.
class OutboundHandleRepository {
  final db.AppDatabase _db;

  OutboundHandleRepository(
    this._db, {
    // the protocol in use, see `providers.dart`
    this.protocol24 = const bool.fromEnvironment('RP_PROTOCOL24'),
  });

  final bool protocol24;

  /// Whether a row's mailbox is of the other protocol. Telling takes the
  /// public key, derived from the private one, and rows never change either.
  final Map<String, bool> _otherProtocol = {};
  static const _rememberedRows = 1024;

  /// Rows the key was derived for.
  @visibleForTesting
  int keyDerivations = 0;

  /// Conversations given up by [forgetConversation], until a mailbox is asked
  /// for again: an update still on its way must not store one.
  final Set<String> _forgotten = {};

  bool isForgotten(String conversationId) =>
      _forgotten.contains(conversationId);

  /// Conversations a mailbox was asked for in this run of the app.
  final Set<String> _askedFor = {};

  /// A conversation id as channels and groups have it: 32 bytes, hex.
  static final _conversationId = RegExp(r'^[0-9a-f]{64}$');

  /// Deletes the mailboxes of [conversationId], e.g. of a group that was left,
  /// in one transaction with [alsoDelete]. That runs first and returns false
  /// if the mailboxes are to stay.
  Future<void> forgetConversation(
    String conversationId, {
    Future<bool> Function()? alsoDelete,
  }) async {
    var added = false;
    try {
      await _db.transaction(() async {
        if (!(await alsoDelete?.call() ?? true)) return;
        // Saves look this up in their own transaction, so one asked for
        // while this one runs sees the outcome.
        added = _forgotten.add(conversationId);
        await (_db.delete(
          _db.outboundHandles,
        )..where((t) => t.conversationId.equals(conversationId))).go();
      });
    } catch (_) {
      if (added) _forgotten.remove(conversationId);
      rethrow;
    }
  }

  /// Deletes the mailboxes of conversations this device no longer has: no
  /// channel, group or open invite, left over from groups left by earlier
  /// versions. Rows without a conversation id of the usual form stay, and so
  /// do mailboxes asked for in this run: a new group has its mailbox before
  /// its row. Call before the mailboxes are handed to the network client.
  Future<void> forgetUnowned() async {
    await _db.transaction(() async {
      final rows = await _db.select(_db.outboundHandles).get();
      final owned = {
        for (final row in await _db.select(_db.channels).get())
          row.conversationId,
        for (final row in await _db.select(_db.groupChannels).get())
          row.groupId,
        for (final row in await _db.select(_db.groupInvites).get()) row.groupId,
      };
      final unowned = {
        for (final row in rows)
          if (row.conversationId case final id?
              when _conversationId.hasMatch(id) &&
                  !owned.contains(id) &&
                  !_askedFor.contains(id))
            id,
      };
      if (unowned.isEmpty) return;
      await (_db.delete(
        _db.outboundHandles,
      )..where((t) => t.conversationId.isIn(unowned))).go();
    });
  }

  /// The newest still-valid own OH for [conversationId] (T42: a channel can hold
  /// more than one own mailbox now, so this returns the freshest non-expired
  /// row instead of asserting a single row) on the running protocol.
  Future<db.OutboundHandle?> getByConversationId(String conversationId) async {
    final rows =
        await (_db.select(_db.outboundHandles)
              ..where(
                (t) =>
                    t.conversationId.equals(conversationId) &
                    t.expiresAt.isBiggerThanValue(DateTime.now()),
              )
              ..orderBy([(t) => drift.OrderingTerm.desc(t.expiresAt)]))
            .get();
    return firstOfRunningProtocol(rows);
  }

  /// The first of [rows] that is not a mailbox of the other protocol.
  Future<db.OutboundHandle?> firstOfRunningProtocol(
    List<db.OutboundHandle> rows,
  ) async {
    for (final row in rows) {
      if (!await _isOtherProtocol(row)) return row;
    }
    return null;
  }

  Future<bool> _isOtherProtocol(db.OutboundHandle row) async {
    final key = '${row.ohId}:${HEX.encode(row.keypairBytes)}';
    final known = _otherProtocol[key];
    if (known != null) return known;
    keyDerivations++;
    final handle = await toRegistration(row);
    if (_otherProtocol.length >= _rememberedRows) {
      _otherProtocol.remove(_otherProtocol.keys.first);
    }
    return _otherProtocol[key] = handle.isOtherProtocol(protocol24: protocol24);
  }

  /// Whether [conversationId] has an own mailbox which is not expired.
  Stream<bool> watchHasMailbox(String conversationId) =>
      (_db.select(_db.outboundHandles)
            ..where((t) => t.conversationId.equals(conversationId)))
          .watch()
          .asyncMap(
            (rows) async =>
                await firstOfRunningProtocol([
                  for (final row in rows)
                    if (row.expiresAt.isAfter(DateTime.now())) row,
                ]) !=
                null,
          )
          .distinct();

  /// All persisted own OHs for [conversationId] (T42 multi-OH).
  Future<List<db.OutboundHandle>> getAllByConversationId(
    String conversationId,
  ) {
    return (_db.select(
      _db.outboundHandles,
    )..where((t) => t.conversationId.equals(conversationId))).get();
  }

  /// The persisted OHs to restore at app start: the valid ones, then those
  /// that expired within the last lifetime of a mailbox (7 days). The device
  /// clock may run ahead, and the network layer renews or replaces them.
  Future<List<db.OutboundHandle>> getValidAndRecentlyExpired() async {
    final now = DateTime.now();
    final oldest = now.subtract(const Duration(days: 7));
    final rows = await (_db.select(
      _db.outboundHandles,
    )..where((t) => t.expiresAt.isBiggerThanValue(oldest))).get();
    // Valid ones first: the client uses the first mailbox of a channel.
    return [
      ...rows.where((row) => row.expiresAt.isAfter(now)),
      ...rows.where((row) => !row.expiresAt.isAfter(now)),
    ];
  }

  /// Deletes the row of a mailbox the network layer gave up.
  Future<void> delete(String ohIdHex) async {
    await (_db.delete(
      _db.outboundHandles,
    )..where((t) => t.ohId.equals(ohIdHex))).go();
  }

  /// Persists the latest acknowledged fetch cursor for [ohIdHex].
  Future<void> updateCursor(String ohIdHex, int lastCursor) async {
    await (_db.update(
      _db.outboundHandles,
    )..where((t) => t.ohId.equals(ohIdHex))).write(
      db.OutboundHandlesCompanion(lastCursor: drift.Value(lastCursor)),
    );
  }

  /// Persists the new expiry after a successful OH renewal.
  Future<void> updateExpiry(String ohIdHex, DateTime expiresAt) async {
    await (_db.update(_db.outboundHandles)
          ..where((t) => t.ohId.equals(ohIdHex)))
        .write(db.OutboundHandlesCompanion(expiresAt: drift.Value(expiresAt)));
  }

  /// Maps a persisted row back to an [OHRegistration] for restoring into
  /// the network client after an app restart.
  Future<OHRegistration> toRegistration(db.OutboundHandle row) async {
    return OHRegistration(
      ohId: HEX.decode(row.ohId),
      keypair: await OHKeypair.fromPrivateKeyBytes(
        Uint8List.fromList(row.keypairBytes),
      ),
      expiresAtMs: row.expiresAt.millisecondsSinceEpoch,
      channelId: row.conversationId,
      serverEndpoint: row.serverEndpoint,
      lastCursor: row.lastCursor,
    );
  }

  /// Returns false, storing nothing, if the conversation was given up.
  Future<bool> save(OHRegistration registration) {
    return _db.transaction(() async {
      if (_forgotten.contains(registration.channelId)) return false;
      await _db
          .into(_db.outboundHandles)
          .insert(
            db.OutboundHandlesCompanion.insert(
              ohId: HEX.encode(registration.ohId),
              keypairBytes: registration.keypair.privateKeyBytes,
              serverEndpoint: registration.serverEndpoint!,
              expiresAt: DateTime.fromMillisecondsSinceEpoch(
                registration.expiresAtMs,
              ),
              conversationId: drift.Value(registration.channelId),
            ),
          );
      return true;
    });
  }

  /// Syncs the channel's persisted own-OH rows to exactly [registrations]
  /// (T42 multi-OH): dead mailboxes after a failover are dropped, redundancy
  /// top-ups are added. A row that already existed (same OH id) keeps its
  /// original [OutboundHandles.failedOverAt] marker; brand-new rows are NOT
  /// stamped as failed-over — a redundancy top-up or the very first mailbox is
  /// a normal registration, not a failover, so the channel status page must
  /// not mislabel it.
  Future<void> replaceAllForConversation(
    String conversationId,
    List<OHRegistration> registrations,
  ) async {
    await _db.transaction(() async {
      if (_forgotten.contains(conversationId)) return;
      final existing = await (_db.select(
        _db.outboundHandles,
      )..where((t) => t.conversationId.equals(conversationId))).get();
      final failedOverByOhId = {
        for (final row in existing)
          if (row.failedOverAt != null) row.ohId: row.failedOverAt!,
      };
      await (_db.delete(
        _db.outboundHandles,
      )..where((t) => t.conversationId.equals(conversationId))).go();
      for (final registration in registrations) {
        if (registration.serverEndpoint == null) continue;
        final ohIdHex = HEX.encode(registration.ohId);
        await _db
            .into(_db.outboundHandles)
            .insert(
              db.OutboundHandlesCompanion.insert(
                ohId: ohIdHex,
                keypairBytes: registration.keypair.privateKeyBytes,
                serverEndpoint: registration.serverEndpoint!,
                expiresAt: DateTime.fromMillisecondsSinceEpoch(
                  registration.expiresAtMs,
                ),
                conversationId: drift.Value(conversationId),
                lastCursor: drift.Value(registration.lastCursor),
                failedOverAt: drift.Value(failedOverByOhId[ohIdHex]),
              ),
            );
      }
    });
  }

  /// Returns our own OH descriptor for [conversationId], registering a new OH via
  /// [client] if no valid one is persisted yet. A mailbox of an earlier app
  /// version or of the other protocol ([OHRegistration.isOf]) is never handed
  /// out.
  ///
  /// Returns null when registration is currently not possible (e.g. no
  /// connected Full Node) — callers should then fall back to a v1 QR code
  /// without an `oh` field.
  Future<OHDescriptor?> ensureOwnDescriptor(
    RedPandaClient client,
    String conversationId,
  ) async {
    _forgotten.remove(conversationId);
    _askedFor.add(conversationId);
    final valid = await getAllByConversationId(conversationId)
      ..removeWhere((row) => !row.expiresAt.isAfter(DateTime.now()))
      ..sort((a, b) => b.expiresAt.compareTo(a.expiresAt));
    for (final row in valid) {
      final existing = await toRegistration(row);
      if (!existing.isOf(protocol24: protocol24)) continue;
      return OHDescriptor(
        serverEndpoint: row.serverEndpoint,
        handleId: existing.ohId,
        authPublicKey: existing.keypair.publicKeyBytes,
      );
    }

    try {
      final registration = await client.registerOutboundHandle(
        channelId: conversationId,
      );
      // Without a server endpoint the registration never reached a Full Node;
      // don't persist it and let the caller fall back to a v1 QR code.
      if (registration.serverEndpoint == null) return null;

      if (!await save(registration)) return null;
      return OHDescriptor(
        serverEndpoint: registration.serverEndpoint!,
        handleId: registration.ohId,
        authPublicKey: registration.keypair.publicKeyBytes,
      );
    } catch (_) {
      return null;
    }
  }
}

final outboundHandleRepositoryProvider = Provider<OutboundHandleRepository>((
  ref,
) {
  final database = ref.watch(dbProvider);
  return OutboundHandleRepository(database);
});
