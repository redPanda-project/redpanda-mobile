import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/domain/resend_plan.dart' show longBackoffFrom;
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// Data access for MS08 groups: the group rows, member lists, buffered
/// unknown-epoch items, pending and unsent invites and per-member delivery
/// receipts.
class GroupRepository {
  final AppDatabase _db;

  /// What a group change may measure, as the network client judges it.
  final GroupBudgets Function() _budgets;

  GroupRepository(this._db, {GroupBudgets Function()? budgets})
    : _budgets = budgets ?? _protocolBudgets;

  // The sizes of the protocol in use, see `providers.dart`.
  static const OnionBudgets _onion = bool.fromEnvironment('RP_PROTOCOL24')
      ? OnionBudgets24()
      : OnionBudgets23();

  static GroupBudgets _protocolBudgets() =>
      RedPandaLightClient.groupBudgets(_onion);

  final _stored = StreamController<GroupStateUpdate>.broadcast();

  /// Every state update once it is stored.
  Stream<GroupStateUpdate> get stored => _stored.stream;

  /// The underlying database, for callers that need adjacent tables
  /// (e.g. resolving a 1:1 channel label for a joining member).
  AppDatabase get database => _db;

  Stream<List<GroupChannelRow>> watchGroups() {
    return _db.select(_db.groupChannels).watch();
  }

  Future<GroupChannelRow?> getGroup(String groupId) {
    return (_db.select(
      _db.groupChannels,
    )..where((t) => t.groupId.equals(groupId))).getSingleOrNull();
  }

  Future<List<GroupChannelRow>> getAllGroups() {
    return _db.select(_db.groupChannels).get();
  }

  /// Whether any message is stored under [conversationId].
  Future<bool> hasMessages(String conversationId) async {
    final query = _db.select(_db.messages)
      ..where((t) => t.conversationId.equals(conversationId))
      ..limit(1);
    return (await query.get()).isNotEmpty;
  }

  Future<bool> isGroup(String conversationId) async {
    return await getGroup(conversationId) != null;
  }

  Future<List<GroupMemberRow>> getMembers(String groupId) {
    return (_db.select(
      _db.groupMembers,
    )..where((t) => t.groupId.equals(groupId))).get();
  }

  Stream<List<GroupMemberRow>> watchMembers(String groupId) {
    return (_db.select(
      _db.groupMembers,
    )..where((t) => t.groupId.equals(groupId))).watch();
  }

  /// Creates the local group row plus its initial member list. The invites
  /// over the 1:1 conversations [inviteOver] are stored as unsent with it.
  Future<void> insertGroup({
    required String groupId,
    required String label,
    required bool isAdmin,
    required String myMemberId,
    required String mySignSeed,
    required String myX25519Priv,
    required int keyEpoch,
    required List<GroupMemberInfo> members,
    List<String> inviteOver = const [],
    String? inviterId,
    String? inviterChannel,
  }) async {
    await _db.transaction(() async {
      await _db
          .into(_db.groupChannels)
          .insert(
            GroupChannelsCompanion.insert(
              groupId: groupId,
              label: label,
              isAdmin: drift.Value(isAdmin),
              myMemberId: myMemberId,
              mySignSeed: mySignSeed,
              myX25519Priv: myX25519Priv,
              keyEpoch: drift.Value(keyEpoch),
              createdAt: drift.Value(DateTime.now()),
              inviterId: drift.Value(inviterId),
              inviterChannel: drift.Value(inviterChannel),
            ),
            mode: drift.InsertMode.insertOrReplace,
          );
      await _replaceMembers(groupId, members);
      for (final conversationId in inviteOver) {
        await _db
            .into(_db.unsentInvites)
            .insert(
              UnsentInvitesCompanion.insert(
                groupId: groupId,
                conversationId: conversationId,
              ),
              mode: drift.InsertMode.insertOrIgnore,
            );
      }
    });
  }

  /// Applies a [GroupStateUpdate] snapshot from the network isolate:
  /// label, epoch, crypto state, pending rotations, member list and the
  /// unknown-epoch item buffer are replaced wholesale.
  Future<void> applyStateUpdate(GroupStateUpdate update) async =>
      (await storeStateUpdate(update))?.call();

  /// [applyStateUpdate] without the announcement on [stored], which is
  /// returned to be run once a surrounding transaction is through.
  Future<void Function()?> storeStateUpdate(GroupStateUpdate update) async {
    final applied = await _db.transaction(() async {
      final before = await getGroup(update.groupId);
      if (before == null) return false; // the group was left
      // Of the membership which a new join replaced.
      if (update.myMemberIdHex.isNotEmpty &&
          update.myMemberIdHex != before.myMemberId) {
        return false;
      }
      await _storeLines(before, update);
      final own = update.members
          .where((m) => m.memberIdHex == before.myMemberId)
          .firstOrNull;
      // From the own entry as well, so that an update which leaves the flag
      // unset takes nothing away.
      // Null keeps what is stored.
      final bool? isAdmin = update.isAdmin
          ? true
          : update.isOut
          ? false
          : own?.isAdmin;
      await (_db.update(
        _db.groupChannels,
      )..where((t) => t.groupId.equals(update.groupId))).write(
        GroupChannelsCompanion(
          label: drift.Value(update.label),
          keyEpoch: drift.Value(update.keyEpoch),
          cryptoState: drift.Value(update.cryptoStateJson),
          isAdmin: isAdmin == null
              ? const drift.Value.absent()
              : drift.Value(isAdmin),
          isOut: drift.Value(update.isOut),
          hasQueued: drift.Value(update.hasQueued),
          behind: drift.Value(
            update.behind.isEmpty ? null : jsonEncode(update.behind.toList()),
          ),
          pendingRotations: drift.Value(
            update.pendingRotations.isEmpty
                ? null
                : jsonEncode({
                    for (final entry in update.pendingRotations.entries)
                      entry.key: HEX.encode(entry.value),
                  }),
          ),
        ),
      );
      // A new key epoch starts a new chain.
      if (update.keyEpoch > before.keyEpoch) {
        await MessageRepository(_db).clearResends(update.groupId);
      }
      // Whoever is removed gets nothing old, also not when added again.
      final present = {for (final m in update.members) m.memberIdHex};
      if (!update.isOut && present.contains(before.myMemberId)) {
        final gone = [
          for (final m in await getMembers(update.groupId))
            if (!present.contains(m.memberId)) m.memberId,
        ];
        await (_db.delete(_db.messageReceipts)..where(
              (t) =>
                  t.conversationId.equals(update.groupId) &
                  t.memberId.isIn(gone) &
                  t.delivered.equals(false),
            ))
            .go();
        await (_db.delete(_db.chainCounters)..where(
              (t) =>
                  t.conversationId.equals(update.groupId) &
                  t.memberId.isIn(gone),
            ))
            .go();
      }
      await _replaceMembers(update.groupId, update.members);
      // In the same step: a removal later on must find no answer left.
      await forgetAnswered(update);
      await (_db.delete(
        _db.groupPendingItems,
      )..where((t) => t.groupId.equals(update.groupId))).go();
      for (final item in update.pendingItems) {
        await _db
            .into(_db.groupPendingItems)
            .insert(
              GroupPendingItemsCompanion.insert(
                groupId: update.groupId,
                payload: Uint8List.fromList(item),
                receivedAt: DateTime.now(),
              ),
            );
      }
      return true;
    });
    return applied ? () => _stored.add(update) : null;
  }

  /// Keeps the chat lines in step with [update]: one row per change in force,
  /// none for those which lost. Lines the update does not name stay, a client
  /// forgets old ones.
  Future<void> _storeLines(
    GroupChannelRow before,
    GroupStateUpdate update,
  ) async {
    final groupId = update.groupId;
    if (update.lostIds.isNotEmpty) {
      await (_db.delete(_db.messages)..where(
            (t) =>
                t.conversationId.equals(groupId) &
                t.type.equals(MessageType.groupChange) &
                t.messageId.isIn(update.lostIds.map(groupLineMessageId)),
          ))
          .go();
    }
    for (final line in update.lines) {
      final id = groupLineMessageId(line.id);
      final known =
          await (_db.select(_db.messages)..where(
                (t) =>
                    t.conversationId.equals(groupId) & t.messageId.equals(id),
              ))
              .getSingleOrNull();
      if (known != null) continue;
      final content = encodeGroupLine(
        line,
        signerName: line.signerName.isEmpty ? null : line.signerName,
        // A name which came by message has its line; the next change repeats
        // it, and after a restart the client no longer knows that.
        renamedTo: line.renamedTo == before.label ? null : line.renamedTo,
      );
      if (content == null) continue;
      await _insertLine(groupId, content, id);
    }
  }

  Future<void> _insertLine(String groupId, String content, String messageId) {
    return _db
        .into(_db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: groupId,
            content: content,
            timestamp: DateTime.now(),
            // Outside the send lifecycle: never sent, acknowledged or retried.
            status: MessageStatus.received,
            type: MessageType.groupChange,
            direction: const drift.Value(MessageDirection.incoming),
            messageId: drift.Value(messageId),
          ),
          mode: drift.InsertMode.insertOrIgnore,
        );
  }

  /// Fixes who gets the own message: the members of now, without those added
  /// after [writtenAt]. Kept as receipt rows; the own one says that it is
  /// done. Does nothing a second time. True if there is no other member: the
  /// message is for nobody.
  Future<bool> noteRecipients({
    required String conversationId,
    required String messageId,
    required String ownMemberId,
    required DateTime writtenAt,
  }) {
    return _db.transaction(() async {
      // Before the first key the member list is not the group's yet.
      if (((await getGroup(conversationId))?.keyEpoch ?? 0) == 0) return false;
      final noted =
          await (_db.select(_db.messageReceipts)..where(
                (t) =>
                    t.conversationId.equals(conversationId) &
                    t.messageId.equals(messageId) &
                    t.memberId.equals(ownMemberId),
              ))
              .get();
      if (noted.isNotEmpty) return false;
      final members = await getMembers(conversationId);
      // No member list yet: it is noted once there is one.
      if (members.isEmpty) return false;
      final late = await _addedAfter(conversationId, writtenAt);
      for (final member in members) {
        if (late.contains(member.memberId)) continue;
        if (member.memberId == ownMemberId) continue;
        await _db
            .into(_db.messageReceipts)
            .insert(
              MessageReceiptsCompanion.insert(
                conversationId: conversationId,
                messageId: messageId,
                memberId: member.memberId,
              ),
              mode: drift.InsertMode.insertOrIgnore,
            );
      }
      await _db
          .into(_db.messageReceipts)
          .insert(
            MessageReceiptsCompanion.insert(
              conversationId: conversationId,
              messageId: messageId,
              memberId: ownMemberId,
            ),
          );
      return members.every((m) => m.memberId == ownMemberId);
    });
  }

  /// The messages whose recipients are noted, see [noteRecipients].
  Future<Set<String>> notedMessages({
    required String conversationId,
    required String ownMemberId,
  }) async {
    final rows =
        await (_db.select(_db.messageReceipts)..where(
              (t) =>
                  t.conversationId.equals(conversationId) &
                  t.memberId.equals(ownMemberId),
            ))
            .get();
    return {for (final r in rows) r.messageId};
  }

  /// The members whom a change line newer than [time] names as added.
  Future<Set<String>> _addedAfter(String groupId, DateTime time) async {
    final lines =
        await (_db.select(_db.messages)..where(
              (t) =>
                  t.conversationId.equals(groupId) &
                  t.type.equals(MessageType.groupChange) &
                  t.timestamp.isBiggerThanValue(time),
            ))
            .get();
    return {
      for (final line in lines)
        for (final entry
            in (jsonDecode(line.content) as Map<String, dynamic>)['added']
                    as List? ??
                const [])
          (entry as List).first as String,
    };
  }

  /// The present members who are to get the message: those noted for it.
  /// Where that was not done: all but those added after it was written.
  Future<Set<String>> recipients({
    required String conversationId,
    required String messageId,
    required String ownMemberId,
  }) async {
    final members = {
      for (final m in await getMembers(conversationId))
        if (m.memberId != ownMemberId) m.memberId,
    };
    final message =
        await (_db.select(_db.messages)..where(
              (t) =>
                  t.conversationId.equals(conversationId) &
                  t.messageId.equals(messageId),
            ))
            .getSingleOrNull();
    if (message == null) return members;
    final receipts =
        await (_db.select(_db.messageReceipts)..where(
              (t) =>
                  t.conversationId.equals(conversationId) &
                  t.messageId.equals(messageId),
            ))
            .get();
    final noted = {for (final r in receipts) r.memberId};
    if (noted.contains(ownMemberId)) return members.intersection(noted);
    return members.difference(
      await _addedAfter(conversationId, message.timestamp),
    );
  }

  /// Who of the [recipients] has not confirmed the message, and who of those
  /// has no copy in their mailbox either.
  Future<({Set<String> all, Set<String> notDeposited})> unconfirmedMembers({
    required String conversationId,
    required String messageId,
    required String ownMemberId,
  }) async {
    final members = await recipients(
      conversationId: conversationId,
      messageId: messageId,
      ownMemberId: ownMemberId,
    );
    final receipts =
        await (_db.select(_db.messageReceipts)..where(
              (t) =>
                  t.conversationId.equals(conversationId) &
                  t.messageId.equals(messageId),
            ))
            .get();
    final byMember = {for (final r in receipts) r.memberId: r};
    final all = {
      for (final id in members)
        if (!(byMember[id]?.delivered ?? false)) id,
    };
    return (
      all: all,
      notDeposited: {
        for (final id in all)
          if (!(byMember[id]?.routed ?? false)) id,
      },
    );
  }

  /// Gives up what still could be sent in [groupId].
  Future<void> failWaitingMessages(String groupId) async {
    await (_db.update(_db.messages)..where(
          (t) =>
              t.conversationId.equals(groupId) &
              (t.status.equals(MessageStatus.pending) |
                  (t.status.equals(MessageStatus.sent) &
                      t.lastRetryAt.isNotNull()) |
                  (t.status.equals(MessageStatus.failed) &
                      t.retryCount.isBiggerOrEqualValue(longBackoffFrom))),
        ))
        .write(
          const MessagesCompanion(
            status: drift.Value(MessageStatus.failed),
            // final: not taken up again (see resend_plan.dart)
            retryCount: drift.Value(0),
          ),
        );
  }

  Future<GroupLedger> _storedLedger(GroupChannelRow row) async =>
      GroupLedger.open(
        await toRegistration(row),
        nowMs: DateTime.now().millisecondsSinceEpoch,
      );

  /// Whether an own leave is asked for or under way, by the stored state.
  Future<bool> isLeaving(GroupChannelRow row) async =>
      (await _storedLedger(row)).leaving;

  /// Whether the own leave was through, by the stored state.
  Future<bool> isLeftDone(GroupChannelRow row) async =>
      (await _storedLedger(row)).leftDone;

  /// Whether making another member admin still fits a change. True where the
  /// stored state cannot tell.
  Future<bool> handOverFits(GroupChannelRow row) async {
    try {
      // Row and members of one moment, for the key and the measurement.
      final state = await _db.transaction(
        () async => toRegistration(await getGroup(row.groupId) ?? row),
      );
      // Measured anew only when the members, the name, the key or the budgets
      // change, not with every state stored.
      final of = jsonEncode([
        _budgets().plain,
        state.myMemberIdHex,
        state.label,
        state.keyEpoch,
        for (final m in state.members)
          [
            m.memberIdHex,
            m.displayName,
            m.ohId,
            m.ohEndpoint,
            m.x25519PubHex,
            m.role,
          ],
      ]);
      final known = _handOver[row.groupId];
      if (known != null && known.$1 == of) return await known.$2;
      handOverMeasured++;
      final answer = Future(
        () => GroupLedger.open(
          state,
          nowMs: DateTime.now().millisecondsSinceEpoch,
        ),
      ).then((ledger) => ledger.handOverFits(_budgets));
      _handOver[row.groupId] = (of, answer);
      try {
        return await answer;
      } catch (_) {
        _handOver.remove(row.groupId);
        rethrow;
      }
    } catch (e) {
      debugPrint('GroupRepository: size of ${row.groupId} not known: $e');
      return true;
    }
  }

  /// By group id: what [handOverFits] last measured, and for what.
  final Map<String, (String, Future<bool>)> _handOver = {};

  @visibleForTesting
  int handOverMeasured = 0;

  /// Whether the second-admin suggestion is due: three or more members, this
  /// device the only admin, not shown before, and a change can still be made.
  Future<bool> suggestSecondAdmin(String groupId) async {
    final group = await getGroup(groupId);
    if (group == null ||
        !group.isAdmin ||
        group.isOut ||
        group.secondAdminSuggested) {
      return false;
    }
    final members = await getMembers(groupId);
    return members.length >= 3 &&
        members.where((m) => memberToInfo(m).isAdmin).length == 1 &&
        !isKeyChangeStuck(group) &&
        await handOverFits(group);
  }

  Future<void> noteSecondAdminSuggested(String groupId) async {
    await (_db.update(
      _db.groupChannels,
    )..where((t) => t.groupId.equals(groupId))).write(
      const GroupChannelsCompanion(secondAdminSuggested: drift.Value(true)),
    );
  }

  /// Sets the admin flag from the own member entry, in groups with a key.
  Future<void> adminFromOwnEntry() => _db.customUpdate(
    AppDatabase.adminFromOwnEntry,
    updates: {_db.groupChannels},
  );

  Future<void> updateMemberMailbox(
    String groupId,
    String memberId, {
    required List<int> ohId,
    required String ohEndpoint,
  }) async {
    await (_db.update(_db.groupMembers)..where(
          (t) => t.groupId.equals(groupId) & t.memberId.equals(memberId),
        ))
        .write(
          GroupMembersCompanion(
            ohId: drift.Value(HEX.encode(ohId)),
            ohEndpoint: drift.Value(ohEndpoint),
          ),
        );
  }

  Future<void> _replaceMembers(
    String groupId,
    List<GroupMemberInfo> members,
  ) async {
    await (_db.delete(
      _db.groupMembers,
    )..where((t) => t.groupId.equals(groupId))).go();
    for (final member in members) {
      await _db
          .into(_db.groupMembers)
          .insert(
            GroupMembersCompanion.insert(
              groupId: groupId,
              memberId: member.memberIdHex,
              displayName: member.displayName,
              ohId: drift.Value(
                member.ohId != null ? HEX.encode(member.ohId!) : null,
              ),
              ohEndpoint: drift.Value(member.ohEndpoint),
              x25519Pub: member.x25519PubHex,
              role: member.role,
            ),
            mode: drift.InsertMode.insertOrReplace,
          );
    }
  }

  /// Rebuilds the [GroupRegistration] for restoring a persisted group into
  /// the network client after an app restart.
  Future<GroupRegistration> toRegistration(GroupChannelRow row) async {
    final members = await getMembers(row.groupId);
    final pendingItems = await (_db.select(
      _db.groupPendingItems,
    )..where((t) => t.groupId.equals(row.groupId))).get();

    return GroupRegistration(
      groupId: row.groupId,
      label: row.label,
      isAdmin: row.isAdmin,
      myMemberIdHex: row.myMemberId,
      mySignSeed: HEX.decode(row.mySignSeed),
      myX25519Priv: HEX.decode(row.myX25519Priv),
      keyEpoch: row.keyEpoch,
      members: [for (final member in members) memberToInfo(member)],
      cryptoStateJson: row.cryptoState,
      pendingItems: [for (final item in pendingItems) item.payload.toList()],
      pendingRotations: _pendingRotations(row),
    );
  }

  static Map<String, List<int>> _pendingRotations(GroupChannelRow row) {
    final json = row.pendingRotations;
    if (json == null || json.isEmpty) return const {};
    final decoded = jsonDecode(json) as Map<String, dynamic>;
    return {
      for (final entry in decoded.entries)
        entry.key: HEX.decode(entry.value as String),
    };
  }

  /// Whether the group is too large for its last key change: the other
  /// members did not get the key and cannot read new messages (T236).
  static bool isKeyChangeStuck(GroupChannelRow row) => _pendingRotations(
    row,
  ).values.any((box) => isOversizeRotationBox(box, _onion));

  static GroupMemberInfo memberToInfo(GroupMemberRow row) {
    return GroupMemberInfo(
      memberIdHex: row.memberId,
      displayName: row.displayName,
      ohId: row.ohId != null ? HEX.decode(row.ohId!) : null,
      ohEndpoint: row.ohEndpoint,
      x25519PubHex: row.x25519Pub,
      role: row.role,
    );
  }

  /// Removes the group and everything stored under its id: messages, receipts,
  /// buffered items, members, a pending invite and unsent ones. With
  /// [keepMessages] the messages stay. Without a group row no message is
  /// touched: the id of an invite comes from the peer.
  Future<void> deleteGroup(String groupId, {bool keepMessages = false}) async {
    await _db.transaction(() async {
      if (!keepMessages && await getGroup(groupId) != null) {
        await (_db.delete(
          _db.messages,
        )..where((t) => t.conversationId.equals(groupId))).go();
        await (_db.delete(
          _db.reactions,
        )..where((t) => t.conversationId.equals(groupId))).go();
      }
      await (_db.delete(
        _db.groupMembers,
      )..where((t) => t.groupId.equals(groupId))).go();
      await (_db.delete(
        _db.groupPendingItems,
      )..where((t) => t.groupId.equals(groupId))).go();
      await (_db.delete(
        _db.messageReceipts,
      )..where((t) => t.conversationId.equals(groupId))).go();
      await (_db.delete(
        _db.chainCounters,
      )..where((t) => t.conversationId.equals(groupId))).go();
      await deleteInvite(groupId);
      await deleteUnsentInvites(groupId);
      await (_db.delete(
        _db.joinAnswers,
      )..where((t) => t.groupId.equals(groupId))).go();
      // The draft goes in any case; how far was read stays with the messages.
      final state = _db.chatStates.conversationId.equals(groupId);
      if (keepMessages) {
        await (_db.update(_db.chatStates)..where((_) => state)).write(
          const ChatStatesCompanion(draft: drift.Value(null)),
        );
      } else {
        await (_db.delete(_db.chatStates)..where((_) => state)).go();
      }
      await (_db.delete(
        _db.groupChannels,
      )..where((t) => t.groupId.equals(groupId))).go();
    });
  }

  // -----------------------------------------------------------------------
  // Invites (Decision 8)
  // -----------------------------------------------------------------------

  static const int maxJoinAnswersPerContact = 5;
  static const int maxJoinAnswers = 100;
  static const Duration joinAnswerLifetime = Duration(days: 7);

  /// Writes what a handshake leaves to do: an invite for a proposal, a row of
  /// `join_answers` for an answer on the admin device. True for the latter.
  Future<bool> storeHandshake(
    GroupHandshakeEvent event, {
    required bool Function(String conversationId) isForgotten,
  }) {
    final groupId = event.groupIdHex;
    return _db.transaction(() async {
      // The contact may have been removed meanwhile.
      if (isForgotten(event.channelId) && !await _hasChannel(event.channelId)) {
        return false;
      }
      final group = await getGroup(groupId);
      if (event.isProposal) {
        // Ignore proposals for groups we are already in (re-sent invites).
        // Out of one, an admin may invite again.
        if (group != null && (!group.isOut || await isLeaving(group))) {
          return false;
        }
        // A group id is never the id of a 1:1 channel.
        if (await _hasChannel(groupId)) return false;
        await insertInvite(
          groupId: groupId,
          groupName: event.groupName ?? 'Group',
          adminMemberId: event.adminMemberIdHex ?? '',
          conversationId: event.channelId,
        );
        return false;
      }
      if (group == null || !group.isAdmin) return false;
      final memberId = event.memberIdHex;
      final x25519Pub = event.x25519PubHex;
      final ohId = event.ohId;
      if (memberId == null || x25519Pub == null || ohId == null) return false;
      if ((await getMembers(groupId)).any((m) => m.memberId == memberId)) {
        return false;
      }
      final answer = GroupHandshake.accept(
        groupIdHex: groupId,
        memberIdHex: memberId,
        x25519PubHex: x25519Pub,
        ohId: ohId,
        ohEndpoint: event.ohEndpoint ?? '',
      );
      // Who answers again has given up the earlier membership.
      await (_db.delete(_db.joinAnswers)..where(
            (t) =>
                t.groupId.equals(groupId) &
                t.conversationId.equals(event.channelId),
          ))
          .go();
      await _db
          .into(_db.joinAnswers)
          .insert(
            JoinAnswersCompanion.insert(
              groupId: groupId,
              memberId: memberId,
              conversationId: event.channelId,
              handshake: Uint8List.fromList(answer.encode()),
              receivedAt: DateTime.now(),
            ),
            mode: drift.InsertMode.insertOrReplace,
          );
      await _keepNewestJoinAnswers(
        maxJoinAnswersPerContact,
        of: event.channelId,
      );
      await _keepNewestJoinAnswers(maxJoinAnswers);
      return true;
    });
  }

  Future<bool> _hasChannel(String id) async =>
      await (_db.select(
        _db.channels,
      )..where((t) => t.conversationId.equals(id))).getSingleOrNull() !=
      null;

  Future<void> _keepNewestJoinAnswers(int count, {String? of}) =>
      _db.customUpdate(
        'DELETE FROM join_answers WHERE rowid IN (SELECT rowid FROM '
        'join_answers ${of == null ? '' : 'WHERE conversation_id = ? '}'
        'ORDER BY received_at DESC, rowid DESC LIMIT -1 OFFSET $count)',
        variables: [if (of != null) drift.Variable.withString(of)],
        updates: {_db.joinAnswers},
      );

  /// The groups with join answers to deal with.
  Future<Set<String>> joinAnswerGroups() async => {
    for (final row in await _db.select(_db.joinAnswers).get()) row.groupId,
  };

  Future<List<JoinAnswerRow>> getJoinAnswers(String groupId) {
    return (_db.select(_db.joinAnswers)
          ..where((t) => t.groupId.equals(groupId))
          ..orderBy([(t) => drift.OrderingTerm.asc(t.receivedAt)]))
        .get();
  }

  Future<bool> hasJoinAnswer(String groupId, String memberId) async =>
      (await getJoinAnswers(groupId)).any((r) => r.memberId == memberId);

  Future<void> deleteJoinAnswer(String groupId, String memberId) async {
    await (_db.delete(_db.joinAnswers)..where(
          (t) => t.groupId.equals(groupId) & t.memberId.equals(memberId),
        ))
        .go();
  }

  Future<void> dropOldJoinAnswers() async {
    await (_db.delete(_db.joinAnswers)..where(
          (t) => t.receivedAt.isSmallerThanValue(
            DateTime.now().subtract(joinAnswerLifetime),
          ),
        ))
        .go();
  }

  /// Drops the join answers of those [update] lists as members.
  Future<void> forgetAnswered(GroupStateUpdate update) async {
    await (_db.delete(_db.joinAnswers)..where(
          (t) =>
              t.groupId.equals(update.groupId) &
              t.memberId.isIn([for (final m in update.members) m.memberIdHex]),
        ))
        .go();
  }

  Future<void> insertInvite({
    required String groupId,
    required String groupName,
    required String adminMemberId,
    required String conversationId,
  }) async {
    await _db
        .into(_db.groupInvites)
        .insert(
          GroupInvitesCompanion.insert(
            groupId: groupId,
            groupName: groupName,
            adminMemberId: adminMemberId,
            conversationId: conversationId,
            receivedAt: DateTime.now(),
          ),
          mode: drift.InsertMode.insertOrReplace,
        );
  }

  Stream<List<GroupInviteRow>> watchInvites() {
    return _db.select(_db.groupInvites).watch();
  }

  Future<GroupInviteRow?> getInvite(String groupId) {
    return (_db.select(
      _db.groupInvites,
    )..where((t) => t.groupId.equals(groupId))).getSingleOrNull();
  }

  Future<void> deleteInvite(String groupId) async {
    await (_db.delete(
      _db.groupInvites,
    )..where((t) => t.groupId.equals(groupId))).go();
  }

  // -----------------------------------------------------------------------
  // Invites still to be sent (admin side)
  // -----------------------------------------------------------------------

  /// In the order they were stored.
  Future<List<UnsentInviteRow>> getUnsentInvites() {
    return (_db.select(_db.unsentInvites)..orderBy([
          (_) => drift.OrderingTerm(
            expression: const drift.CustomExpression<int>('rowid'),
          ),
        ]))
        .get();
  }

  Future<bool> hasUnsentInvite(String groupId, String conversationId) async {
    final query = _db.select(_db.unsentInvites)
      ..where(
        (t) =>
            t.groupId.equals(groupId) & t.conversationId.equals(conversationId),
      );
    return await query.getSingleOrNull() != null;
  }

  Future<void> deleteUnsentInvites(String groupId) async {
    await (_db.delete(
      _db.unsentInvites,
    )..where((t) => t.groupId.equals(groupId))).go();
  }

  Future<void> deleteUnsentInvite(String groupId, String conversationId) async {
    await (_db.delete(_db.unsentInvites)..where(
          (t) =>
              t.groupId.equals(groupId) &
              t.conversationId.equals(conversationId),
        ))
        .go();
  }

  // -----------------------------------------------------------------------
  // Per-member delivery receipts (Decision 13)
  // -----------------------------------------------------------------------

  Future<void> markReceipt({
    required String conversationId,
    required String messageId,
    required String memberId,
    bool routed = false,
    bool delivered = false,
  }) async {
    await _db.transaction(() async {
      // The group may have been left while the ack was on its way.
      if (!await isGroup(conversationId)) return;
      final existing =
          await (_db.select(_db.messageReceipts)..where(
                (t) =>
                    t.conversationId.equals(conversationId) &
                    t.messageId.equals(messageId) &
                    t.memberId.equals(memberId),
              ))
              .getSingleOrNull();
      await _db
          .into(_db.messageReceipts)
          .insert(
            MessageReceiptsCompanion.insert(
              conversationId: conversationId,
              messageId: messageId,
              memberId: memberId,
              routed: drift.Value(routed || (existing?.routed ?? false)),
              delivered: drift.Value(
                delivered || (existing?.delivered ?? false),
              ),
            ),
            mode: drift.InsertMode.insertOrReplace,
          );
    });
  }

  /// True when every one of the [recipients] has the given receipt flag for
  /// the message (Decision 13: routed/delivered only when ALL confirmed).
  Future<bool> allMembersConfirmed({
    required String conversationId,
    required String messageId,
    required String ownMemberId,
    required bool delivered,
  }) async {
    final members = await recipients(
      conversationId: conversationId,
      messageId: messageId,
      ownMemberId: ownMemberId,
    );
    final receipts =
        await (_db.select(_db.messageReceipts)..where(
              (t) =>
                  t.conversationId.equals(conversationId) &
                  t.messageId.equals(messageId),
            ))
            .get();
    final confirmed = {
      for (final receipt in receipts)
        if (delivered ? receipt.delivered : receipt.routed) receipt.memberId,
    };
    return members.isNotEmpty && confirmed.containsAll(members);
  }
}

final groupRepositoryProvider = Provider<GroupRepository>((ref) {
  return GroupRepository(ref.watch(dbProvider));
});

/// The names shown in one group.
final groupNamesProvider = FutureProvider.family<GroupNames, String>((
  ref,
  groupId,
) async {
  final members = await ref.watch(groupMembersProvider(groupId).future);
  final groups = await ref.watch(groupsProvider.future);
  final group = groups.where((g) => g.groupId == groupId).firstOrNull;
  final db = ref.watch(dbProvider);
  final channel = group?.inviterChannel;
  final inviter = channel == null
      ? null
      : await (db.select(
          db.channels,
        )..where((t) => t.conversationId.equals(channel))).getSingleOrNull();
  return GroupNames(
    myMemberId: group?.myMemberId ?? '',
    inviterId: group?.inviterId,
    // An inviter not named yet has no name of its own here.
    inviterLabel: inviter?.openCode == false ? inviter?.label : null,
    members: {for (final m in members) m.memberId: m.displayName},
  );
});

/// See [GroupRepository.suggestSecondAdmin].
final suggestSecondAdminProvider = FutureProvider.family<bool, String>((
  ref,
  groupId,
) {
  ref.watch(groupsProvider);
  ref.watch(groupMembersProvider(groupId));
  return ref.watch(groupRepositoryProvider).suggestSecondAdmin(groupId);
});

/// Whether this device is out of the group because it left itself.
final groupLeftProvider = FutureProvider.family<bool, String>((
  ref,
  groupId,
) async {
  final groups = await ref.watch(groupsProvider.future);
  final group = groups.where((g) => g.groupId == groupId).firstOrNull;
  if (group == null || !group.isOut) return false;
  final db = ref.watch(dbProvider);
  final lines =
      await (db.select(db.messages)..where(
            (t) =>
                t.conversationId.equals(groupId) &
                t.type.equals(MessageType.groupChange),
          ))
          .get();
  return lines.any((l) => isOwnLeaveLine(l.content, group.myMemberId));
});

/// Whether an own leave of a group is asked for or has not been confirmed.
final groupLeavingProvider = FutureProvider.family<bool, String>((
  ref,
  groupId,
) async {
  ref.watch(groupsProvider);
  final repository = ref.watch(groupRepositoryProvider);
  final group = await repository.getGroup(groupId);
  return group != null && await repository.isLeaving(group);
});

/// All groups this device is a member of, as a live stream.
final groupsProvider = StreamProvider<List<GroupChannelRow>>((ref) {
  return ref.watch(groupRepositoryProvider).watchGroups();
});

/// Pending group invites, as a live stream.
final groupInvitesProvider = StreamProvider<List<GroupInviteRow>>((ref) {
  return ref.watch(groupRepositoryProvider).watchInvites();
});

/// Member list of one group, as a live stream.
final groupMembersProvider =
    StreamProvider.family<List<GroupMemberRow>, String>((ref, groupId) {
      return ref.watch(groupRepositoryProvider).watchMembers(groupId);
    });
