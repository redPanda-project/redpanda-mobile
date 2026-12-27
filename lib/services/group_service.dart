import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// Orchestrates MS08 group lifecycle on the app side: create, invite,
/// accept, membership changes and renames. Everything crypto- and
/// network-side lives in the light client; this service wires the
/// handshake events and persists the group rows.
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

  StreamSubscription<GroupHandshakeEvent>? _handshakeSub;
  Timer? _rotationRetryTimer;
  final Duration _retryInterval;

  /// How long a member change waits for the previous list to be stored, and
  /// a rotation for its own state before its boxes are sent.
  final Duration storeWait;

  /// Groups whose last rotation was not stored in time, with the epoch the
  /// database had when the wait ran out. The periodic pass takes care of them.
  final Map<String, int> _undelivered = {};

  /// Per group: the end of the queue of key rotations, and the member list of
  /// the last one. Not [installed] means it is unknown whether it took place.
  final Map<String, Future<void>> _turns = {};
  final Map<String, ({List<GroupMemberInfo> members, bool installed})>
  _rotated = {};

  /// Per group: the member list of the last rotation that did take place.
  final Map<String, List<GroupMemberInfo>> _installed = {};

  /// Per group: the member ids of the rotations with unknown outcome since.
  final Map<String, List<Set<String>>> _unsure = {};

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

  /// Groups whose invite is being accepted right now.
  final Set<String> _accepting = {};

  GroupService(
    this._client,
    this._groups,
    this._outboundHandles, {
    this._retryInterval = rotationRetryInterval,
    this.storeWait = const Duration(seconds: 5),
  });

  void start() {
    _handshakeSub ??= _client.stateUpdates.of<GroupHandshakeEvent>().listen(
      (event) => unawaited(
        _handleHandshake(event).catchError(
          (Object e) =>
              debugPrint('GroupService: failed to handle handshake: $e'),
        ),
      ),
    );
    // Side by side: neither pass waits for the other.
    _rotationRetryTimer ??= Timer.periodic(_retryInterval, (_) {
      void failed(Object e) =>
          debugPrint('GroupService: retry pass failed: $e');
      unawaited(retryUnsentInvites().catchError(failed));
      unawaited(retryPendingRotations().catchError(failed));
    });
  }

  Future<void> stop() async {
    await _handshakeSub?.cancel();
    _handshakeSub = null;
    _rotationRetryTimer?.cancel();
    _rotationRetryTimer = null;
  }

  /// Re-sends sealed rotation boxes that could not be delivered yet
  /// (periodic; also invoked once on startup after the restore).
  Future<void> retryPendingRotations() async {
    for (final row in await _groups.getAllGroups()) {
      final pending = row.pendingRotations;
      final late = _undelivered[row.groupId];
      if (late == null &&
          (pending == null || pending.isEmpty || pending == '{}')) {
        continue;
      }
      // Stored now: this call delivers it. Else the client emits it again.
      if (late != null && row.keyEpoch > late) _undelivered.remove(row.groupId);
      try {
        await _inTurn(
          row.groupId,
          () => _client.retryPendingRotations(
            row.groupId,
            storedEpoch: row.keyEpoch,
          ),
        );
      } catch (e) {
        debugPrint(
          'GroupService: rotation boxes for ${row.groupId} still pending: $e',
        );
      }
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

    final me = GroupMemberInfo(
      memberIdHex: myMemberId,
      displayName: 'Me',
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
      // Done with, or nothing left to invite to or to invite over.
      if (_done.contains((row.groupId, row.conversationId)) ||
          await _groups.getGroup(row.groupId) == null ||
          await _channelLabel(row.conversationId) == null) {
        await _dropInvite(row.groupId, row.conversationId);
        continue;
      }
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

    // The group is already there if an earlier attempt could not send the
    // answer: send it again with the same identity, the one the network
    // client has registered.
    final stored = await _ownMember(groupId);
    final me = stored == null
        ? await _joinLocally(invite)
        : await _withCurrentMailbox(groupId, stored);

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
  /// group and registers it with the network client.
  Future<GroupMemberInfo> _joinLocally(GroupInviteRow invite) async {
    final groupId = invite.groupId;
    final signKeys = await crypto.signatures.signer.generateKeyPair();
    final x25519Keys = await crypto.e2e.dh.generateKeyPair();
    final myMemberId = HEX.encode(signKeys.publicKey.bytes);

    final ownDescriptor = await _outboundHandles.ensureOwnDescriptor(
      _client,
      groupId,
    );
    if (ownDescriptor == null) {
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
      ohId: ownDescriptor.handleId,
      ohEndpoint: ownDescriptor.serverEndpoint,
      x25519PubHex: HEX.encode(x25519Keys.publicKey.bytes),
      role: GroupMemberInfo.roleMember,
    );

    await _groups.insertGroup(
      groupId: groupId,
      label: invite.groupName,
      isAdmin: false,
      myMemberId: myMemberId,
      mySignSeed: HEX.encode(signKeys.privateKey.bytes),
      myX25519Priv: HEX.encode(x25519Keys.privateKey.bytes),
      keyEpoch: 0,
      members: [pinnedAdmin, me],
    );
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

  /// Removes [memberId] from the group and rotates the key so the removed
  /// member cannot read new messages (Decision 12).
  Future<void> removeMember(String groupId, String memberId) =>
      _inTurn(groupId, () => _removeMember(groupId, memberId));

  Future<void> _removeMember(String groupId, String memberId) async {
    final group = await _groups.getGroup(groupId);
    if (group == null || !group.isAdmin) {
      throw StateError('only the group admin can remove members');
    }
    final members = await _currentMembers(groupId);
    final remaining = [
      for (final member in members)
        if (member.memberIdHex != memberId) member,
    ];
    if (remaining.length == members.length) return; // not a member
    if (!await _stillAdmin(groupId)) return;
    await _rotate(groupId, remaining);
  }

  /// Whether the group is still here to be changed, asked again after a wait.
  Future<bool> _stillAdmin(String groupId) async =>
      (await _groups.getGroup(groupId))?.isAdmin ?? false;

  /// Runs [change] after the earlier ones of [groupId], failed or not.
  Future<void> _inTurn(String groupId, Future<void> Function() change) {
    final result = (_turns[groupId] ?? Future<void>.value()).then(
      (_) => change(),
    );
    _turns[groupId] = result.catchError((Object _) {});
    return result;
  }

  Future<void> _rotate(String groupId, List<GroupMemberInfo> members) async {
    void remember({required bool installed}) {
      _rotated[groupId] = (members: members, installed: installed);
      if (installed) {
        _installed[groupId] = members;
        _unsure.remove(groupId);
      } else {
        (_unsure[groupId] ??= []).add({for (final m in members) m.memberIdHex});
      }
    }

    final group = await _groups.getGroup(groupId);
    if (group == null) return; // the group was left while this one waited
    final before = group.keyEpoch;
    // The boxes are sent only after the database has the new epoch: a restart
    // in between would otherwise rotate to the same epoch with another secret.
    try {
      await _client.rotateGroupKeyDeferred(groupId, members: members);
      remember(installed: true);
    } on TimeoutException {
      remember(installed: false);
      rethrow;
    } on WorkerRestartedError {
      remember(installed: false);
      rethrow;
    }
    await _deliverOnceStored(groupId, members, before);
  }

  /// Sends the boxes of the rotation to [members] as soon as the database
  /// has its epoch (above [before]) and list. If that takes longer than
  /// [storeWait], nothing is sent here; the periodic retry does it.
  Future<void> _deliverOnceStored(
    String groupId,
    List<GroupMemberInfo> members,
    int before,
  ) async {
    final expected = {for (final member in members) member.memberIdHex};
    const step = Duration(milliseconds: 50);
    for (var waited = Duration.zero; ; waited += step) {
      final row = await _groups.getGroup(groupId);
      if (row == null) {
        _undelivered.remove(groupId); // the group is gone
        return;
      }
      final stored =
          row.keyEpoch > before &&
          setEquals({
            for (final member in await _groups.getMembers(groupId))
              member.memberId,
          }, expected);
      if (stored) {
        _undelivered.remove(groupId);
        await _client.retryPendingRotations(groupId, storedEpoch: row.keyEpoch);
        return;
      }
      if (waited >= storeWait) {
        // Late, or the write failed: the client emits the state again, and
        // the periodic pass delivers once it is stored.
        _undelivered[groupId] = row.keyEpoch;
        await _client.retryPendingRotations(groupId, storedEpoch: row.keyEpoch);
        return;
      }
      await Future<void>.delayed(step);
    }
  }

  /// The member list to base the next change on. A rotation reaches the
  /// database through its state update; [_rotate] normally waits for that,
  /// but not for longer than [storeWait]. Waits up to [storeWait] more, then
  /// takes the list of the rotation.
  Future<List<GroupMemberInfo>> _currentMembers(String groupId) async {
    final last = _rotated[groupId];
    final expected = last == null
        ? null
        : {for (final member in last.members) member.memberIdHex};
    const step = Duration(milliseconds: 50);
    for (var waited = Duration.zero; ; waited += step) {
      final rows = await _groups.getMembers(groupId);
      final matches =
          expected == null ||
          setEquals({for (final row in rows) row.memberId}, expected);
      if (!matches && waited < storeWait) {
        await Future<void>.delayed(step);
        continue;
      }
      if (last != null && !last.installed) {
        // Waited once. Unless the database has one of the unsure lists by
        // now, the last certain one holds. Without one, the database tells
        // for now, and the notes stay until a list has been stored: it may
        // still arrive later.
        final certain = _installed[groupId];
        final stored = {for (final row in rows) row.memberId};
        final tookPlace =
            _unsure[groupId]?.any((ids) => setEquals(ids, stored)) ?? false;
        if (!tookPlace && certain != null) return certain;
        if (tookPlace) {
          _rotated.remove(groupId);
          _installed.remove(groupId);
          _unsure.remove(groupId);
        }
      } else if (last != null && !matches) {
        return last.members;
      }
      return [for (final row in rows) GroupRepository.memberToInfo(row)];
    }
  }

  /// Renames the group (admin only) and broadcasts the change.
  Future<void> renameGroup(String groupId, String label) async {
    final group = await _groups.getGroup(groupId);
    if (group == null || !group.isAdmin) {
      throw StateError('only the group admin can rename the group');
    }
    _checkName(label);
    // In turn, so it never overlaps a rotation that seals with the old name.
    await _inTurn(groupId, () async {
      // The group may have been left while this one waited.
      final current = await _groups.getGroup(groupId);
      if (current == null || !current.isAdmin) return;
      await _client.sendGroupInfoUpdate(groupId, label);
    });
  }

  /// Leaves the group locally (v1: no leave protocol — the admin removes
  /// unreachable members; our mailbox is given up).
  Future<void> leaveGroup(String groupId) {
    _undelivered.remove(groupId);
    _rotated.remove(groupId);
    _installed.remove(groupId);
    _unsure.remove(groupId);
    return _discardGroup(groupId);
  }

  /// Removes the group from the database, then from the network client: what
  /// registers it after reading its row has done so by then.
  /// [onlyIf] is asked in the same transaction; false keeps everything.
  Future<void> _discardGroup(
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
    if (discarded) _client.unregisterGroup(groupId);
  }

  /// Restores persisted groups into the network client on startup and
  /// retries undelivered rotation boxes.
  Future<void> restorePersistedGroups() async {
    final groups = await _groups.getAllGroups();
    for (final row in groups) {
      final registration = await _groups.toRegistration(row);
      // The group may have been left, or joined anew, since the rows were read.
      final current = await _groups.getGroup(row.groupId);
      if (current?.myMemberId != registration.myMemberIdHex) continue;
      _client.registerGroup(registration);
      if (registration.pendingRotations.isNotEmpty) {
        unawaited(
          _inTurn(
            row.groupId,
            () => _client.retryPendingRotations(
              row.groupId,
              storedEpoch: row.keyEpoch,
            ),
          ).catchError((Object e) {
            debugPrint(
              'GroupService: rotation boxes for ${row.groupId} still '
              'pending: $e',
            );
          }),
        );
      }
    }
  }

  Future<void> _handleHandshake(GroupHandshakeEvent event) async {
    if (event.isProposal) {
      // Ignore proposals for groups we are already in (re-sent invites).
      if (await _groups.getGroup(event.groupIdHex) != null) return;
      // A group id is never the id of a 1:1 channel.
      if (await _channelLabel(event.groupIdHex) != null) return;
      await _groups.insertInvite(
        groupId: event.groupIdHex,
        groupName: event.groupName ?? 'Group',
        adminMemberId: event.adminMemberIdHex ?? '',
        conversationId: event.channelId,
      );
      return;
    }

    // One at a time per group, each accept rotates the member list.
    await _inTurn(event.groupIdHex, () => _admit(event));
  }

  Future<void> _admit(GroupHandshakeEvent event) async {
    // JoinAccept: only meaningful on the admin device of that group.
    final group = await _groups.getGroup(event.groupIdHex);
    if (group == null || !group.isAdmin) return;
    final memberId = event.memberIdHex;
    final x25519Pub = event.x25519PubHex;
    final ohId = event.ohId;
    if (memberId == null || x25519Pub == null || ohId == null) return;

    final infos = [...await _currentMembers(event.groupIdHex)];
    if (infos.any((m) => m.memberIdHex == memberId)) return; // duplicate
    // Admission uses the smaller limit: the rotation below carries the
    // whole member list in one cell (T212). Larger existing groups are still
    // restored and keep sending and receiving up to maxGroupMembers, but do
    // not grow; their rotations fit one cell only up to about 12 to 15
    // members, depending on the names (T236).
    if (infos.length + 1 > maxNewGroupMembers) {
      debugPrint(
        'GroupService: rejecting join for ${event.groupIdHex} — group full',
      );
      return;
    }

    // Display name: the label of the 1:1 channel the accept arrived on.
    final channelLabel = await _channelLabel(event.channelId);
    infos.add(
      GroupMemberInfo(
        memberIdHex: memberId,
        displayName: channelLabel ?? 'Member ${infos.length + 1}',
        ohId: ohId,
        ohEndpoint: event.ohEndpoint,
        x25519PubHex: x25519Pub,
        role: GroupMemberInfo.roleMember,
      ),
    );
    if (!await _stillAdmin(event.groupIdHex)) return;
    // The rotation distributes the full member list — including the
    // newcomer's "real" invite (Decision 8).
    await _rotate(event.groupIdHex, infos);
  }

  Future<String?> _channelLabel(String conversationId) async {
    final db = _groups.database;
    final row = await (db.select(
      db.channels,
    )..where((t) => t.conversationId.equals(conversationId))).getSingleOrNull();
    return row?.label;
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
