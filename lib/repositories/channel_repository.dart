import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:redpanda/database/counterpart_oh.dart';
import 'package:redpanda/database/database.dart' as db;
import 'package:redpanda/repositories/profile_repository.dart';
import 'package:redpanda/services/contact_code_service.dart';
import 'package:redpanda/domain/pairing_record.dart';
import 'package:drift/drift.dart' as drift;
import 'package:hex/hex.dart';
import 'package:redpanda/shared/providers.dart';

abstract class ChannelRepository {
  /// Persists [channel], returning `true` when it was newly added and `false`
  /// when a row for [Channel.id] already existed.
  ///
  /// Re-adding an existing channel is **non-destructive**: all on-device state
  /// the [Channel] value object does not carry — the ratchet state, the pending
  /// reverse-garlic block, the known counterpart mailbox set and the creator role
  /// marker — is preserved. Callers should treat `false` as "already joined"
  /// rather than as a fresh join.
  Future<bool> addChannel(Channel channel);
  Future<List<Channel>> getChannels();
  Stream<List<Channel>> watchChannels();

  /// Stores a freshly generated [channel] as the code being shown: it is no
  /// contact until somebody has used it.
  Future<void> addOpenCode(Channel channel);

  /// The newest open code nobody has used yet, if it is young enough to be
  /// shown again.
  Future<Channel?> unusedCode();

  /// The ids of the open codes nobody has used yet; no chat list shows them.
  Stream<Set<String>> watchUnusedCodes();

  /// Whether somebody has used the code of [conversationId].
  Stream<bool> watchCodeUsed(String conversationId);

  /// Whether [conversationId] is a code this device shows and nobody has used.
  Future<bool> isOwnUnusedCode(String conversationId);

  /// The stored row of one 1:1 chat; null when there is none.
  Stream<db.ChannelRow?> watchRow(String conversationId);

  /// Names a contact by hand; an open code is a contact from then on.
  Future<void> setName(String conversationId, String name);

  /// Takes the name a contact gave itself, cleaned. A name given by hand
  /// stays.
  Future<void> takeContactName(String conversationId, String name);
}

/// How long an unused code is shown again.
const openCodeLifetime = Duration(days: 7);

class DriftChannelRepository implements ChannelRepository {
  final db.AppDatabase _db;

  DriftChannelRepository(this._db);

  @override
  Future<bool> addChannel(Channel channel) async {
    // H8: the channel id is deterministic from `channel_sk`, so re-scanning a
    // QR code for an already-joined channel hits an existing row. This used to
    // be an `INSERT OR REPLACE`, which in SQLite *deletes* the old row — every
    // column the companion does not set (ratchetState, pendingRgb, counterpartOhSet)
    // came back NULL and the two ratchets silently diverged. Existing rows are
    // therefore updated in place, and only with the columns the QR actually
    // carries.
    // For a new row only, and made before the transaction: the first key of
    // the chat is stored with it, so that it is the same after a crash.
    final isCreator = channel.authPrivateKey != null;
    final ratchet = await RatchetSession.create(
      channelKey: channel.encryptionKey,
      isChannelCreator: isCreator,
    );
    final pairing = PairingRecord.initial(channel.id, isCreator: isCreator);
    final label = cleanContactName(channel.label);
    return _db.transaction(() async {
      final existing = await (_db.select(
        _db.channels,
      )..where((t) => t.conversationId.equals(channel.id))).getSingleOrNull();

      if (existing != null) {
        // The stored name stays: the user may have given it.
        // The counterpart descriptor is only ever added, never cleared: a
        // re-scan carries no OH data and must not drop what the rendezvous
        // lookup already found. When it does carry one, it becomes the
        // primary and the already known mailboxes stay behind it, so the
        // "first entry mirrors the primary" invariant holds (TD118).
        // `authPrivateKey` is deliberately absent — a creator re-scanning
        // their own QR is a joiner as far as `Channel.fromJson` is concerned,
        // and losing the role marker would break the ratchet asymmetry.
        final descriptor = channel.counterpartOhDescriptor;
        final ohColumns = counterpartOhColumns(
          descriptor == null
              ? const <OHDescriptor>[]
              : promoteToPrimary(
                  descriptor,
                  knownCounterpartMailboxes(existing),
                ),
        );
        if (descriptor != null) {
          await (_db.update(_db.channels)
                ..where((t) => t.conversationId.equals(channel.id)))
              .write(ohColumns);
        }
        return false;
      }

      final newDescriptor = channel.counterpartOhDescriptor;
      final newOhColumns = counterpartOhColumns(
        newDescriptor == null ? const <OHDescriptor>[] : [newDescriptor],
      );
      await _db
          .into(_db.channels)
          .insert(
            db.ChannelsCompanion.insert(
              conversationId: channel.id,
              label: label.isEmpty ? unnamedContact : label,
              encryptionKey: HEX.encode(channel.encryptionKey),
              channelSecret: drift.Value(HEX.encode(channel.channelSecret)),
              authPrivateKey: drift.Value(
                channel.authPrivateKey != null
                    ? HEX.encode(channel.authPrivateKey!)
                    : null,
              ),
              authPublicKey: HEX.encode(channel.authPublicKey),
              // All four counterpart mailbox columns come from one place so
              // the primary stays the head of the set (TD118).
              counterpartOhEndpoint: newOhColumns.counterpartOhEndpoint,
              counterpartOhId: newOhColumns.counterpartOhId,
              counterpartOhPublicKey: newOhColumns.counterpartOhPublicKey,
              counterpartOhSet: newOhColumns.counterpartOhSet,
              lastSeen: drift.Value(DateTime.now()),
              ratchetState: drift.Value(ratchet.toStored()),
              pairing: drift.Value(pairing.toColumn()),
            ),
          );
      return true;
    });
  }

  @override
  Future<List<Channel>> getChannels() async {
    final channelDataList = await _db.select(_db.channels).get();
    return channelDataList.map(_mapToDomain).toList();
  }

  @override
  Stream<db.ChannelRow?> watchRow(String conversationId) => (_db.select(
    _db.channels,
  )..where((t) => t.conversationId.equals(conversationId))).watchSingleOrNull();

  @override
  Stream<List<Channel>> watchChannels() {
    return _db.select(_db.channels).watch().map((rows) {
      return rows.map(_mapToDomain).toList();
    });
  }

  /// No counterpart mailbox is known and there is no message.
  drift.Expression<bool> _unused(db.$ChannelsTable channel) =>
      channel.counterpartOhId.isNull() &
      channel.counterpartOhSet.isNull() &
      drift.notExistsQuery(
        _db.select(_db.messages)
          ..where((m) => m.conversationId.equalsExp(channel.conversationId)),
      );

  drift.SimpleSelectStatement<db.$ChannelsTable, db.ChannelRow>
  _unusedCodes() =>
      _db.select(_db.channels)
        ..where((t) => t.openCode.equals(true) & _unused(t));

  @override
  Future<void> addOpenCode(Channel channel) => _db.transaction(() async {
    await addChannel(channel);
    await (_db.update(_db.channels)
          ..where((t) => t.conversationId.equals(channel.id)))
        .write(const db.ChannelsCompanion(openCode: drift.Value(true)));
  });

  @override
  Future<Channel?> unusedCode() async {
    final query = _unusedCodes()
      // By row, not by time: a clock set back must not revive an older one.
      ..orderBy([
        (t) => drift.OrderingTerm.desc(const drift.CustomExpression('rowid')),
      ])
      ..limit(1);
    final row = await query.getSingleOrNull();
    if (row == null) return null;
    // The time of creation. A clock set back leaves the code usable.
    final created = row.lastSeen;
    return created != null &&
            DateTime.now().difference(created) > openCodeLifetime
        ? null
        : _mapToDomain(row);
  }

  @override
  Stream<Set<String>> watchUnusedCodes() => _unusedCodes()
      .watch()
      .map((rows) => {for (final row in rows) row.conversationId})
      .distinct(setEquals);

  @override
  Stream<bool> watchCodeUsed(String conversationId) =>
      (_db.select(_db.channels)..where(
            (t) => t.conversationId.equals(conversationId) & _unused(t).not(),
          ))
          .watch()
          .map((rows) => rows.isNotEmpty)
          .distinct();

  @override
  Future<bool> isOwnUnusedCode(String conversationId) async {
    final row =
        await (_unusedCodes()
              ..where((t) => t.conversationId.equals(conversationId)))
            .getSingleOrNull();
    return row?.authPrivateKey != null;
  }

  @override
  Future<void> setName(String conversationId, String name) async {
    await (_db.update(
      _db.channels,
    )..where((t) => t.conversationId.equals(conversationId))).write(
      db.ChannelsCompanion(
        label: drift.Value(name),
        nameByHand: const drift.Value(true),
        openCode: const drift.Value(false),
      ),
    );
  }

  @override
  Future<void> takeContactName(String conversationId, String name) async {
    final cleaned = cleanContactName(name);
    if (cleaned.isEmpty || cleaned == unnamedContact) return;
    await (_db.update(_db.channels)..where(
          (t) =>
              t.conversationId.equals(conversationId) &
              t.nameByHand.equals(false) &
              t.label.equals(cleaned).not(),
        ))
        .write(
          db.ChannelsCompanion(
            label: drift.Value(cleaned),
            openCode: const drift.Value(false),
          ),
        );
  }

  Channel _mapToDomain(db.ChannelRow data) {
    OHDescriptor? ohDescriptor;
    if (data.counterpartOhEndpoint != null &&
        data.counterpartOhId != null &&
        data.counterpartOhPublicKey != null) {
      ohDescriptor = OHDescriptor(
        serverEndpoint: data.counterpartOhEndpoint!,
        handleId: HEX.decode(data.counterpartOhId!),
        authPublicKey: HEX.decode(data.counterpartOhPublicKey!),
      );
    }

    return Channel(
      label: data.label,
      // v4 channels always persist the secret; the `??` only guards the
      // impossible legacy-row case (v3 rows are wiped by the v17 migration).
      channelSecret: data.channelSecret != null
          ? HEX.decode(data.channelSecret!)
          : const <int>[],
      encryptionKey: HEX.decode(data.encryptionKey),
      authPrivateKey: data.authPrivateKey != null
          ? HEX.decode(data.authPrivateKey!)
          : null,
      authPublicKey: HEX.decode(data.authPublicKey),
      counterpartOhDescriptor: ohDescriptor,
    );
  }
}

final channelRepositoryProvider = Provider<ChannelRepository>((ref) {
  final db = ref.watch(dbProvider);
  return DriftChannelRepository(db);
});

final channelsProvider = StreamProvider<List<Channel>>((ref) {
  final repo = ref.watch(channelRepositoryProvider);
  return repo.watchChannels();
});

final unusedCodesProvider = StreamProvider<Set<String>>(
  (ref) => ref.watch(channelRepositoryProvider).watchUnusedCodes(),
);

/// The channels which are contacts: all but the codes nobody has used.
/// Loading until both are known, so that no unused code shows for a moment.
final contactsProvider = Provider<AsyncValue<List<Channel>>>((ref) {
  final unused = ref.watch(unusedCodesProvider);
  final channels = ref.watch(channelsProvider);
  if (unused.hasValue) {
    return channels.whenData(
      (all) => [
        for (final channel in all)
          if (!unused.requireValue.contains(channel.id)) channel,
      ],
    );
  }
  return unused.hasError
      ? AsyncError(unused.error!, unused.stackTrace!)
      : const AsyncLoading();
});

final channelRowProvider = StreamProvider.family<db.ChannelRow?, String>(
  (ref, conversationId) =>
      ref.watch(channelRepositoryProvider).watchRow(conversationId),
);
