import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/repositories/profile_repository.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// Orchestrates MS08 group lifecycle on the app side: create, invite,
/// accept, membership changes and renames. Everything crypto- and
/// network-side lives in the light client; this service works off the stored
/// join answers and persists the group rows.
///
/// Join flow (master spec MS08, Decision 8):
///
///   admin --InviteProposal (1:1)--> invitee      [proposal → invite row]
///   invitee: generate identity + group OH, store group (epoch 0)
///   invitee --JoinAccept (1:1)--> admin          [accept → member + rotate]
///   admin: rotateGroupKey(all members incl. newcomer)
///   invitee: sealed rotation arrives → epoch installed → group usable
class GroupService {
  /// Longest group name, in characters; it travels in the invite.
  static const int maxNameLength = 64;

  /// Longest group name in UTF-8 bytes, which is what counts on the wire.
  static const int maxNameBytes = 128;

  /// Why [name] is too long for a group, null if it fits.
  static String? nameError(String name) {
    if (name.characters.length > maxNameLength) {
      return 'group names are limited to $maxNameLength characters';
    }
    if (utf8.encode(name).length > maxNameBytes) {
      return 'group names are limited to $maxNameBytes bytes; emoji and '
          'non-Latin letters take several';
    }
    return null;
  }

  final RedPandaClient _client;
  final GroupRepository _groups;
  final OutboundHandleRepository _outboundHandles;

  StreamSubscription<GroupStateUpdate>? _storedSub;
  Timer? _rotationRetryTimer;
  final Duration _retryInterval;

  /// Per group: the end of the queue of admissions.
  final Map<String, Future<void>> _turns = {};

  /// Per group: the members asked to be added and not yet stored. They count
  /// towards the size limit.
  final Map<String, Set<String>> _admitting = {};

  /// Groups whose leave was asked for in this run and is not dropped: the
  /// stored state may not say so yet.
  final Set<String> _leaveAsked = {};

  /// Per group: the epoch and box holders of the last deposit asked for.
  final Map<String, (int, Set<String>)> _deposited = {};

  /// How often undelivered sealed rotation boxes are retried. Decision 10
  /// relies on rotations arriving reliably — a member without its rotation
  /// is stuck buffering.
  static const Duration rotationRetryInterval = Duration(minutes: 1);

  /// Groups whose invites the periodic pass leaves alone: still being created,
  /// or failed with rows that could not be deleted.
  final Set<String> _creating = {};

  /// Invites (group, conversation) that need no further send but whose row
  /// could not be deleted.
  final Set<(String, String)> _done = {};

  /// Whether a pass of [retryUnsentInvites] is running.
  bool _retryingInvites = false;

  /// Groups with a pass over their join answers that has not started yet.
  final Set<String> _waiting = {};

  /// Groups whose invite is being accepted right now.
  final Set<String> _accepting = {};

  GroupService(
    this._client,
    this._groups,
    this._outboundHandles, {
    this._retryInterval = rotationRetryInterval,
  });

  void start() {
    _storedSub ??= _groups.stored.listen(
      (update) => unawaited(
        _onStored(update).catchError(
          (Object e) => debugPrint(
            'GroupService: rotation boxes for ${update.groupId} still '
            'pending: $e',
          ),
        ),
      ),
    );
    // Side by side: neither pass waits for the other.
    _rotationRetryTimer ??= Timer.periodic(_retryInterval, (_) {
      void failed(Object e) =>
          debugPrint('GroupService: retry pass failed: $e');
      unawaited(retryUnsentInvites().catchError(failed));
      unawaited(retryPendingRotations().catchError(failed));
      unawaited(workOffJoinAnswers().catchError(failed));
    });
  }

  /// A join answer for [groupId] has been stored.
  void onJoinAnswer(String groupId) => unawaited(
    _workOff(groupId).catchError(
      (Object e) => debugPrint('GroupService: join answers: ${e.runtimeType}'),
    ),
  );

  /// Stores [event] and works it off; the app does the first with the batch.
  @visibleForTesting
  Future<void> handleHandshake(GroupHandshakeEvent event) async {
    if (await _groups.storeHandshake(
      event,
      isForgotten: _outboundHandles.isForgotten,
    )) {
      await _workOff(event.groupIdHex);
    }
  }

  /// Adds who has answered an invite and waits in the database for it.
  Future<void> workOffJoinAnswers() async {
    await _groups.dropOldJoinAnswers();
    // Side by side: a group does not wait for another.
    await Future.wait([
      for (final groupId in await _groups.joinAnswerGroups()) _workOff(groupId),
    ]);
  }

  /// One pass at a time per group, and at most one more waiting for it.
  Future<void> _workOff(String groupId) {
    if (!_waiting.add(groupId)) return Future.value();
    return _inTurn(groupId, () async {
      _waiting.remove(groupId);
      for (final answer in await _groups.getJoinAnswers(groupId)) {
        // Gone while an earlier one was added.
        if (!await _groups.hasJoinAnswer(groupId, answer.memberId)) continue;
        try {
          await _admit(answer);
        } catch (e) {
          // Stays for the next pass.
          debugPrint('GroupService: not added yet (${e.runtimeType})');
        }
      }
    });
  }

  Future<void> stop() async {
    await _storedSub?.cancel();
    _storedSub = null;
    _rotationRetryTimer?.cancel();
    _rotationRetryTimer = null;
  }

  /// What follows from a state that is stored now: the own leave is through,
  /// or boxes may go out.
  Future<void> _onStored(GroupStateUpdate update) async {
    final groupId = update.groupId;
    if (update.leftDone) {
      await _discardGroup(groupId);
      return;
    }
    if (!update.leaving) _leaveAsked.remove(groupId);
    if (update.hasQueued) {
      _admitting[groupId]?.removeAll([
        for (final m in update.members) m.memberIdHex,
      ]);
    } else {
      // Nothing waits, so whoever was not added will not be.
      _admitting.remove(groupId);
    }
    final holders = update.pendingRotations.keys.toSet();
    final last = _deposited[groupId];
    if (last != null &&
        last.$1 == update.keyEpoch &&
        last.$2.containsAll(holders)) {
      return;
    }
    _deposited[groupId] = (update.keyEpoch, holders);
    await _client.retryPendingRotations(
      groupId,
      storedEpoch: update.keyEpoch,
      storedRevision: update.revision,
    );
  }

  /// Re-sends sealed boxes that could not be delivered yet and lets queued
  /// changes be made (periodic; also invoked once on startup).
  Future<void> retryPendingRotations() async {
    for (final row in await _groups.getAllGroups()) {
      await _retry(row);
    }
  }

  Future<void> _retry(GroupChannelRow row) async {
    final pending = row.pendingRotations;
    final revision = GroupLedger.revisionOf(row.cryptoState);
    // A state without a revision holds nothing but these.
    if (revision == 0 &&
        !row.hasQueued &&
        (pending == null || pending.isEmpty || pending == '{}')) {
      return;
    }
    try {
      await _client.retryPendingRotations(
        row.groupId,
        storedEpoch: row.keyEpoch,
        storedRevision: revision,
      );
    } catch (e) {
      debugPrint(
        'GroupService: rotation boxes for ${row.groupId} still pending: $e',
      );
    }
  }

  /// Creates a new group with this device as admin and sends an invite
  /// proposal over each of the given 1:1 channels. Returns the group id.
  /// [onInviteNotSent] names each invite that did not go out; `retried` is
  /// false for one that can never be sent.
  Future<String> createGroup(
    String name,
    List<Channel> inviteChannels, {
    void Function(Channel channel, {required bool retried})? onInviteNotSent,
  }) async {
    _checkName(name);
    if (inviteChannels.length + 1 > maxNewGroupMembers) {
      throw ArgumentError(
        'new groups support at most $maxNewGroupMembers members (MS08, '
        'Decision 2; a key rotation must fit one cell, T212)',
      );
    }

    final groupId = HEX.encode(crypto.random.bytes(32));
    final signKeys = await crypto.signatures.signer.generateKeyPair();
    final x25519Keys = await crypto.e2e.dh.generateKeyPair();
    final myMemberId = HEX.encode(signKeys.publicKey.bytes);

    // Own group OH — the mailbox other members deposit into (Decision 7).
    final ownDescriptor = await _outboundHandles.ensureOwnDescriptor(
      _client,
      groupId,
    );
    if (ownDescriptor == null) {
      throw StateError(
        'could not register a group mailbox (no connected node?)',
      );
    }

    final ownName = limitOwnName(
      await ProfileRepository(_groups.database).ownName() ?? '',
    );
    final me = GroupMemberInfo(
      memberIdHex: myMemberId,
      displayName: ownName.isEmpty ? 'Me' : ownName,
      ohId: ownDescriptor.handleId,
      ohEndpoint: ownDescriptor.serverEndpoint,
      x25519PubHex: HEX.encode(x25519Keys.publicKey.bytes),
      role: GroupMemberInfo.roleAdmin,
    );

    _creating.add(groupId);
    await _groups.insertGroup(
      groupId: groupId,
      label: name,
      isAdmin: true,
      myMemberId: myMemberId,
      mySignSeed: HEX.encode(signKeys.privateKey.bytes),
      myX25519Priv: HEX.encode(x25519Keys.privateKey.bytes),
      keyEpoch: 0,
      members: [me],
      // With the group: a restart from here on still sends them.
      inviteOver: [for (final channel in inviteChannels) channel.id],
    );
    try {
      _client.registerGroup(
        GroupRegistration(
          groupId: groupId,
          label: name,
          isAdmin: true,
          myMemberIdHex: myMemberId,
          mySignSeed: signKeys.privateKey.bytes,
          myX25519Priv: x25519Keys.privateKey.bytes,
          keyEpoch: 0,
          members: [me],
        ),
      );

      // Epoch 1 with only the admin — the group is immediately usable and
      // each accepted invite bumps the epoch with the grown member list.
      await _client.rotateGroupKey(groupId, members: [me], label: name);

      // The group exists by now: a failing invite neither fails the creation
      // nor holds back the other invites.
      for (final channel in inviteChannels) {
        final result = await _trySendInvite(groupId, channel.id);
        if (result != _InviteResult.sent) {
          onInviteNotSent?.call(channel, retried: result == _InviteResult.kept);
        }
      }
    } catch (_) {
      // The caller reports a failure, so nothing is sent later.
      try {
        await _groups.deleteUnsentInvites(groupId);
        _creating.remove(groupId);
      } catch (e) {
        debugPrint('GroupService: invites of $groupId not deleted: $e');
      }
      rethrow;
    }
    _creating.remove(groupId);
    return groupId;
  }

  void _checkName(String name) {
    final error = nameError(name);
    if (error != null) throw ArgumentError(error);
  }

  /// Sends the invites again that could not be sent so far. Does nothing
  /// while an earlier call is still at it.
  Future<void> retryUnsentInvites() async {
    // A send may outlast the interval; its row is there until it is done.
    if (_retryingInvites) return;
    _retryingInvites = true;
    try {
      await _retryUnsentInvites();
    } finally {
      _retryingInvites = false;
    }
  }

  Future<void> _retryUnsentInvites() async {
    for (final row in await _groups.getUnsentInvites()) {
      // The list may be older than a creation that has failed since.
      if (_creating.contains(row.groupId) ||
          !await _groups.hasUnsentInvite(row.groupId, row.conversationId)) {
        continue;
      }
      final group = await _groups.getGroup(row.groupId);
      // Done with, or nothing left to invite to or to invite over.
      if (_done.contains((row.groupId, row.conversationId)) ||
          group == null ||
          !group.isAdmin && !group.isOut ||
          await _channelLabel(row.conversationId) == null) {
        await _dropInvite(row.groupId, row.conversationId);
        continue;
      }
      // A removal may still lose: the invite waits.
      if (group.isOut) continue;
      await _trySendInvite(row.groupId, row.conversationId);
    }
  }

  /// Sends one stored invite and drops its row once there is nothing left to
  /// try. A failure writes nothing, so a row deleted meanwhile stays deleted.
  Future<_InviteResult> _trySendInvite(
    String groupId,
    String conversationId,
  ) async {
    var result = _InviteResult.sent;
    try {
      await sendInvite(groupId, conversationId);
    } catch (e) {
      debugPrint('GroupService: invite for $groupId not sent: $e');
      // Too large stays too large: not worth another attempt.
      if (e is! DepositException || !e.isBadRequest) return _InviteResult.kept;
      result = _InviteResult.refused;
    }
    await _dropInvite(groupId, conversationId);
    return result;
  }

  /// Deletes the row of an invite that is not to be sent (again). A failure
  /// is only logged; the next pass tries the deletion again.
  Future<void> _dropInvite(String groupId, String conversationId) async {
    try {
      await _groups.deleteUnsentInvite(groupId, conversationId);
      _done.remove((groupId, conversationId));
    } catch (e) {
      debugPrint('GroupService: invite for $groupId not deleted: $e');
      _done.add((groupId, conversationId));
    }
  }

  /// Sends (or re-sends) an invite proposal for [groupId] over the 1:1
  /// conversation [conversationId].
  Future<void> sendInvite(String groupId, String conversationId) async {
    final group = await _groups.getGroup(groupId);
    if (group == null || !group.isAdmin) {
      throw StateError('only the group admin can invite members');
    }
    final handshake = GroupHandshake.proposal(
      groupIdHex: groupId,
      groupName: group.label,
      adminMemberIdHex: group.myMemberId,
    );
    await _client.sendGroupHandshake(conversationId, handshake.encode());
  }

  /// Accepts a pending invite: generates the own group identity, registers
  /// a group OH and answers with a JoinAccept over the invite's 1:1
  /// channel. The group becomes usable once the admin's rotation arrives.
  Future<void> acceptInvite(String groupId) async {
    // A second accept while one is running would answer twice.
    if (!_accepting.add(groupId)) return;
    try {
      await _accept(groupId);
    } finally {
      _accepting.remove(groupId);
    }
  }

  Future<void> _accept(String groupId) async {
    final invite = await _groups.getInvite(groupId);
    if (invite == null) {
      throw StateError('no pending invite for group $groupId');
    }
    if (await _channelLabel(groupId) != null) {
      throw StateError('the id of this invite is the one of a 1:1 channel');
    }

    // Out of the group, an invite is a fresh join.
    final before = await _groups.getGroup(groupId);
    final outAs = before != null && before.isOut ? before.myMemberId : null;

    // The group is already there if an earlier attempt could not send the
    // answer: send it again with the same identity, the one the network
    // client has registered.
    final stored = outAs != null ? null : await _ownMember(groupId);
    final me = stored == null
        ? await _joinLocally(invite, outAs: outAs)
        : await _withCurrentMailbox(groupId, stored);
    // Back in meanwhile: the membership stays.
    if (me == null) return;

    final accept = GroupHandshake.accept(
      groupIdHex: groupId,
      memberIdHex: me.memberIdHex,
      x25519PubHex: me.x25519PubHex,
      ohId: me.ohId!,
      ohEndpoint: me.ohEndpoint!,
    );
    await _client.sendGroupHandshake(invite.conversationId, accept.encode());
    await _groups.deleteInvite(groupId);
  }

  /// The own member entry of an already stored group, null without one.
  Future<GroupMemberInfo?> _ownMember(String groupId) async {
    final group = await _groups.getGroup(groupId);
    if (group == null) return null;
    for (final member in await _groups.getMembers(groupId)) {
      if (member.memberId == group.myMemberId) {
        return GroupRepository.memberToInfo(member);
      }
    }
    return null;
  }

  /// [me] with the group mailbox that is valid now, stored if it changed.
  Future<GroupMemberInfo> _withCurrentMailbox(
    String groupId,
    GroupMemberInfo me,
  ) async {
    final descriptor = await _outboundHandles.ensureOwnDescriptor(
      _client,
      groupId,
    );
    if (descriptor == null) {
      throw StateError(
        'could not register a group mailbox (no connected node?)',
      );
    }
    await _groups.updateMemberMailbox(
      groupId,
      me.memberIdHex,
      ohId: descriptor.handleId,
      ohEndpoint: descriptor.serverEndpoint,
    );
    return GroupMemberInfo(
      memberIdHex: me.memberIdHex,
      displayName: me.displayName,
      ohId: descriptor.handleId,
      ohEndpoint: descriptor.serverEndpoint,
      x25519PubHex: me.x25519PubHex,
      role: me.role,
    );
  }

  /// Creates the own identity and group mailbox for [invite], stores the
  /// group and registers it with the network client. With [outAs], the own
  /// member id of a group this device is out of, that group gives way to it,
  /// keeping the chat, only once both are there. Null if by then it no longer
  /// is that or the invite is gone, and nothing was stored.
  Future<GroupMemberInfo?> _joinLocally(
    GroupInviteRow invite, {
    required String? outAs,
  }) async {
    final groupId = invite.groupId;
    final rejoin = outAs != null;
    final signKeys = await crypto.signatures.signer.generateKeyPair();
    final x25519Keys = await crypto.e2e.dh.generateKeyPair();
    final myMemberId = HEX.encode(signKeys.publicKey.bytes);

    // A new mailbox for a new identity, not the one the others know.
    final fresh = rejoin
        ? await _client.registerOutboundHandle(channelId: groupId)
        : null;
    final ownDescriptor = rejoin
        ? null
        : await _outboundHandles.ensureOwnDescriptor(_client, groupId);
    final ohId = fresh?.ohId ?? ownDescriptor?.handleId;
    final ohEndpoint = fresh?.serverEndpoint ?? ownDescriptor?.serverEndpoint;
    if (ohId == null || ohEndpoint == null) {
      throw StateError(
        'could not register a group mailbox (no connected node?)',
      );
    }

    // The pinned admin (Decision 9): rotations must carry its signature.
    // Its X25519 key and OH arrive with the first rotation's member list.
    final pinnedAdmin = GroupMemberInfo(
      memberIdHex: invite.adminMemberId,
      displayName: invite.groupName,
      x25519PubHex: '',
      role: GroupMemberInfo.roleAdmin,
    );
    final me = GroupMemberInfo(
      memberIdHex: myMemberId,
      displayName: 'Me',
      ohId: ohId,
      ohEndpoint: ohEndpoint,
      x25519PubHex: HEX.encode(x25519Keys.publicKey.bytes),
      role: GroupMemberInfo.roleMember,
    );

    Future<void> store() => _groups.insertGroup(
      groupId: groupId,
      label: invite.groupName,
      isAdmin: false,
      myMemberId: myMemberId,
      mySignSeed: HEX.encode(signKeys.privateKey.bytes),
      myX25519Priv: HEX.encode(x25519Keys.privateKey.bytes),
      keyEpoch: 0,
      members: [pinnedAdmin, me],
      inviterId: invite.adminMemberId,
      inviterChannel: invite.conversationId,
    );
    if (fresh == null) {
      final stored = await _groups.database.transaction(() async {
        // Removing the contact takes the invite with it.
        if (await _groups.getInvite(groupId) == null) return false;
        await store();
        return true;
      });
      if (!stored) {
        await _discardGroup(
          groupId,
          onlyIf: () async => await _groups.getInvite(groupId) == null,
        );
        return null;
      }
    } else {
      Future<bool> replace() => _groups.database.transaction(() async {
        // A removal may have lost since the invite was accepted.
        final now = await _groups.getGroup(groupId);
        if (await _groups.getInvite(groupId) == null) return false;
        if (now != null && !now.isOut) await _groups.deleteInvite(groupId);
        if (now == null || !now.isOut || now.myMemberId != outAs) return false;
        // What still waited was written for the membership which ended.
        await _groups.failWaitingMessages(groupId);
        await _groups.deleteGroup(groupId, keepMessages: true);
        await store();
        await _groups.insertInvite(
          groupId: groupId,
          groupName: invite.groupName,
          adminMemberId: invite.adminMemberId,
          conversationId: invite.conversationId,
        );
        await _outboundHandles.replaceAllForConversation(groupId, [fresh]);
        return true;
      });
      final bool replaced;
      try {
        replaced = await replace();
      } catch (_) {
        await _client.releaseOutboundHandle(fresh);
        rethrow;
      }
      if (!replaced) {
        await _client.releaseOutboundHandle(fresh);
        return null;
      }
      // Takes the old mailboxes from the client, and the new one with them.
      _client.unregisterGroup(groupId);
      _deposited.remove(groupId);
      _admitting.remove(groupId);
      _leaveAsked.remove(groupId);
    }
    _client.registerGroup(
      GroupRegistration(
        groupId: groupId,
        label: invite.groupName,
        isAdmin: false,
        myMemberIdHex: myMemberId,
        mySignSeed: signKeys.privateKey.bytes,
        myX25519Priv: x25519Keys.privateKey.bytes,
        keyEpoch: 0,
        members: [pinnedAdmin, me],
      ),
    );
    if (fresh != null) await _client.restoreOutboundHandle(fresh);

    return me;
  }

  /// Drops a pending invite, along with the group an unfinished accept has
  /// already stored (still without a key and without messages).
  Future<void> dismissInvite(String groupId) async {
    await _discardGroup(groupId, onlyIf: () => _isUnfinished(groupId));
    await _groups.deleteInvite(groupId);
  }

  /// Whether dismissing its invite may remove what is stored for [groupId].
  Future<bool> _isUnfinished(String groupId) async {
    final group = await _groups.getGroup(groupId);
    if (group != null && (group.isAdmin || group.keyEpoch > 0)) return false;
    // The id of an invite comes from the peer. Under the one of a 1:1 channel
    // only a group row may go; messages and mailboxes there are the channel's.
    if (await _channelLabel(groupId) != null) return group != null;
    if (await _groups.hasMessages(groupId)) return false;
    // Without a group row an earlier join may have left a mailbox.
    return group != null || !_accepting.contains(groupId);
  }

  /// Removes [memberId] from the group; the key changes with it, so they
  /// cannot read new messages (Decision 12).
  Future<GroupChangeResult> removeMember(String groupId, String memberId) =>
      _change(groupId, GroupIntent.remove(memberId));

  /// Makes [memberId] an admin, or takes that away.
  Future<GroupChangeResult> setAdmin(
    String groupId,
    String memberId,
    bool admin,
  ) => _change(groupId, GroupIntent.setAdmin(memberId, admin));

  /// Hands [intent] to the client, which keeps it until it is carried out.
  Future<GroupChangeResult> _change(String groupId, GroupIntent intent) async {
    final group = await _groups.getGroup(groupId);
    if (group == null || !group.isAdmin) {
      throw StateError('only a group admin can change the group');
    }
    return _client.changeGroup(groupId, intent);
  }

  /// Runs [change] after the earlier ones of [groupId], failed or not.
  Future<void> _inTurn(String groupId, Future<void> Function() change) {
    final result = (_turns[groupId] ?? Future<void>.value()).then(
      (_) => change(),
    );
    _turns[groupId] = result.catchError((Object _) {});
    return result;
  }

  /// Renames the group (admins only). With one admin it is a message, which
  /// also works where the group is too large to change its key.
  Future<GroupChangeResult> renameGroup(String groupId, String label) async {
    final group = await _groups.getGroup(groupId);
    if (group == null || !group.isAdmin) {
      throw StateError('only a group admin can rename the group');
    }
    _checkName(label);
    final admins = (await _groups.getMembers(
      groupId,
    )).where((m) => GroupRepository.memberToInfo(m).isAdmin);
    if (admins.length > 1) {
      return _client.changeGroup(groupId, GroupIntent.rename(label));
    }
    await _client.sendGroupInfoUpdate(groupId, label);
    return GroupChangeResult.done;
  }

  /// Deletes a group this device is out of, also one whose own leave the
  /// others have not confirmed. A group it is back in stays.
  /// False then.
  Future<bool> deleteGroup(String groupId) => _discardGroup(
    groupId,
    onlyIf: () async => (await _groups.getGroup(groupId))?.isOut ?? true,
  );

  /// Whether an own leave has to reach the others before the group goes: an
  /// admin with others.
  Future<bool> tellsOthersFirst(String groupId) async {
    final group = await _groups.getGroup(groupId);
    return group != null &&
        group.isAdmin &&
        !group.isOut &&
        group.keyEpoch > 0 &&
        (await _groups.getMembers(groupId)).length > 1;
  }

  /// Leaves the group. A member is gone at once. An admin first hands the
  /// others a change without them; the group is deleted once that is through,
  /// see [_onStored]. [GroupChangeResult.lastAdmin]: nothing was done.
  /// [GroupChangeResult.tooLarge]: the others cannot be told and nothing was
  /// done; with [untold], the user's consent to that, the group is deleted
  /// here.
  Future<GroupChangeResult> leaveGroup(
    String groupId, {
    bool untold = false,
  }) async {
    final group = await _groups.getGroup(groupId);
    // Asked again: nothing to add, and nothing to delete here, see
    // [deleteGroup].
    if (group != null &&
        (!group.isOut && _leaveAsked.contains(groupId) ||
            await _groups.isLeaving(group))) {
      return GroupChangeResult.queued;
    }
    if (await tellsOthersFirst(groupId)) {
      final result = await _askToLeave(groupId);
      switch (result) {
        case GroupChangeResult.done || GroupChangeResult.queued:
          return result!;
        case GroupChangeResult.lastAdmin:
          return result!;
        case GroupChangeResult.nothingToDo || GroupChangeResult.notAdmin:
          final now = await _groups.getGroup(groupId);
          if (now != null && await _groups.isLeaving(now)) {
            return GroupChangeResult.queued;
          }
        // The others cannot be told: leave on this device only.
        case GroupChangeResult.tooLarge when !untold:
          return result!;
        case GroupChangeResult.tooLarge || null:
          break;
      }
    }
    await _discardGroup(groupId);
    return GroupChangeResult.done;
  }

  /// Null if the client does not know the group.
  Future<GroupChangeResult?> _askToLeave(String groupId) async {
    _leaveAsked.add(groupId);
    var underWay = false;
    try {
      final result = await _client.changeGroup(
        groupId,
        const GroupIntent.leave(),
      );
      underWay =
          result == GroupChangeResult.done ||
          result == GroupChangeResult.queued;
      return result;
    } on GroupNotRegisteredException {
      return null;
    } finally {
      if (!underWay) _leaveAsked.remove(groupId);
    }
  }

  /// Whether leaving is refused until another member is made admin. Not so
  /// where that change cannot fit.
  Future<bool> mustNameAdminFirst(String groupId) async {
    final group = await _soleAdminOf(groupId);
    return group != null && await _groups.handOverFits(group);
  }

  /// Whether leaving leaves the others without an admin, as no change which
  /// would name one fits.
  Future<bool> leavesNoAdmin(String groupId) async {
    final group = await _soleAdminOf(groupId);
    return group != null && !await _groups.handOverFits(group);
  }

  /// The group, if this device is its only admin and there are others.
  Future<GroupChannelRow?> _soleAdminOf(String groupId) async {
    final group = await _groups.getGroup(groupId);
    if (group == null || !group.isAdmin || group.isOut || group.keyEpoch == 0) {
      return null;
    }
    final members = await _groups.getMembers(groupId);
    final admins = members.where(
      (m) => GroupRepository.memberToInfo(m).isAdmin,
    );
    return members.length > 1 && admins.length == 1 ? group : null;
  }

  /// Removes the group from the database, then from the network client: what
  /// registers it after reading its row has done so by then.
  /// [onlyIf] is asked in the same transaction; false keeps everything, and
  /// is returned.
  Future<bool> _discardGroup(
    String groupId, {
    Future<bool> Function()? onlyIf,
  }) async {
    var discarded = false;
    await _outboundHandles.forgetConversation(
      groupId,
      alsoDelete: () async {
        if (onlyIf != null && !await onlyIf()) return false;
        discarded = true;
        // Mailboxes and messages under the id of a 1:1 channel are its own.
        final channel = await _channelLabel(groupId) != null;
        await _groups.deleteGroup(groupId, keepMessages: channel);
        return !channel;
      },
    );
    if (discarded) {
      _deposited.remove(groupId);
      _admitting.remove(groupId);
      _leaveAsked.remove(groupId);
      _client.unregisterGroup(groupId);
    }
    return discarded;
  }

  /// Restores persisted groups into the network client on startup, retries
  /// undelivered rotation boxes and works off join answers.
  Future<void> restorePersistedGroups() async {
    final followUp = await registerPersistedGroups();
    await followUp();
  }

  /// The first part of [restorePersistedGroups], which only registers. The
  /// returned step does the rest, once the mailboxes are restored too.
  Future<Future<void> Function()> registerPersistedGroups() async {
    await _groups.adminFromOwnEntry();
    final groups = await _groups.getAllGroups();
    final leftDone = <String>[];
    final registered = <GroupChannelRow>[];
    for (final row in groups) {
      try {
        // The own leave was through before the app ended.
        if (row.isOut && await _groups.isLeftDone(row)) {
          leftDone.add(row.groupId);
          continue;
        }
        final registration = await _groups.toRegistration(row);
        // The group may have been left, or joined anew, since the rows were
        // read.
        final current = await _groups.getGroup(row.groupId);
        if (current?.myMemberId != registration.myMemberIdHex) continue;
        _client.registerGroup(registration);
        registered.add(row);
      } catch (e) {
        debugPrint('GroupService: group not restored (${e.runtimeType})');
      }
    }
    return () async {
      for (final row in registered) {
        unawaited(_retry(row));
      }
      unawaited(
        workOffJoinAnswers().catchError(
          (Object e) =>
              debugPrint('GroupService: join answers: ${e.runtimeType}'),
        ),
      );
      for (final groupId in leftDone) {
        try {
          await _discardGroup(groupId);
        } catch (e) {
          debugPrint('GroupService: group not discarded (${e.runtimeType})');
        }
      }
    };
  }

  /// Asks for the newcomer of [row] to be added. The row goes if that is
  /// refused, else once a stored state lists them.
  Future<void> _admit(JoinAnswerRow row) async {
    final groupId = row.groupId;
    Future<void> done() => _groups.deleteJoinAnswer(groupId, row.memberId);
    final group = await _groups.getGroup(groupId);
    if (group == null || !group.isAdmin) return done();
    final GroupHandshake answer;
    try {
      answer = GroupHandshake.decode(row.handshake);
    } on FormatException {
      return done();
    }
    final memberId = row.memberId;
    final x25519Pub = answer.acceptX25519PubHex;
    final ohId = answer.acceptOhId;
    if (x25519Pub == null || ohId == null) return done();

    final ids = {for (final m in await _groups.getMembers(groupId)) m.memberId};
    if (ids.contains(memberId)) return done();
    final asked = _admitting.putIfAbsent(groupId, () => {});
    ids.addAll(asked);
    if (ids.contains(memberId)) return; // queued
    // Admission uses the smaller limit: the rotation below carries the
    // whole member list in one cell (T212). Larger existing groups are still
    // restored and keep sending and receiving up to maxGroupMembers, but do
    // not grow; their rotations fit one cell only up to about 12 to 15
    // members, depending on the names (T236).
    if (ids.length + 1 > maxNewGroupMembers) {
      debugPrint('GroupService: rejecting join for $groupId — group full');
      return done();
    }

    // Display name: the label of the 1:1 channel the accept arrived on.
    // A contact not named yet has no name to pass on.
    final channelLabel = await _channelLabel(row.conversationId, named: true);
    asked.add(memberId);
    // The change distributes the full member list, the newcomer's "real"
    // invite (Decision 8).
    var taken = false;
    final GroupChangeResult result;
    try {
      result = await _client.changeGroup(
        groupId,
        GroupIntent.add(
          GroupMemberInfo(
            memberIdHex: memberId,
            displayName: channelLabel ?? 'Member ${ids.length + 1}',
            ohId: ohId,
            ohEndpoint: answer.acceptOhEndpoint,
            x25519PubHex: x25519Pub,
            role: GroupMemberInfo.roleMember,
          ),
        ),
      );
      taken = switch (result) {
        GroupChangeResult.done ||
        GroupChangeResult.queued ||
        GroupChangeResult.nothingToDo => true,
        _ => false,
      };
    } finally {
      if (!taken) asked.remove(memberId);
    }
    // Else the row goes with the stored state which lists the newcomer: made
    // in the client is not yet stored.
    if (!taken) await done();
  }

  /// The name of the 1:1 channel, null without one; with [named] also null
  /// for a contact the user has not named yet.
  Future<String?> _channelLabel(
    String conversationId, {
    bool named = false,
  }) async {
    final db = _groups.database;
    final row = await (db.select(
      db.channels,
    )..where((t) => t.conversationId.equals(conversationId))).getSingleOrNull();
    return row == null || (named && row.openCode) ? null : row.label;
  }
}

enum _InviteResult { sent, kept, refused }

final groupServiceProvider = Provider<GroupService>((ref) {
  return GroupService(
    ref.watch(redPandaClientProvider),
    ref.watch(groupRepositoryProvider),
    ref.watch(outboundHandleRepositoryProvider),
  );
});
