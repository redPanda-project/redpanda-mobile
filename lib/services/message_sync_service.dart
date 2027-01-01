import 'dart:async';

import 'package:drift/drift.dart' show InsertMode, Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/database/counterpart_oh.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/resend_plan.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/message_way_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/profile_repository.dart';
import 'package:redpanda/repositories/reaction_repository.dart';
import 'package:redpanda/services/channel_health.dart';
import 'package:redpanda/services/crypto_state_store.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/services/pairing_service.dart';
import 'package:redpanda/services/picture_service.dart';
import 'package:redpanda/services/sign_service.dart';
import 'package:redpanda/services/storage_error.dart';
import 'package:redpanda/shared/date_from_ms.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// The app's persistence channel: it owns the ONE subscription to the network
/// client's [RedPandaClient.stateUpdates] and writes every state change to the
/// local database, plus the startup restore.
/// What a fetch reports comes as one [ReceivedBatch], written in one
/// transaction before the client may confirm it.
///
/// - persists fetched messages (deduplicated by network message id),
/// - persists OH fetch cursors and renewed expiries,
/// - persists ratchet/garlic session state, own- and counterpart-OH sets, node
///   scores and group state, and routes routing-/channel-ACKs into the
///   outbox (T112: the delivery lifecycle is owned by [OutboxService], this
///   service only owns the subscription that carries the acks),
/// - re-broadcasts mailbox overflow warnings for the UI,
/// - restores persisted OH registrations and channel keys on startup.
///
/// T111: it also owns the ONE restore entry point into the network worker
/// ([restorePersistedState] for startup, [registerChannel] for a channel
/// created or joined afterwards — both via [_registerChannel]). Nothing else
/// in the app hands channel state to the worker; the chat screen used to do
/// it from `build()` with a subset of the arguments.
///
/// T110: a new state event is handled by adding one `case` to [_store] —
/// there is no protocol class, isolate-client branch or facade stream to
/// extend. State this service does NOT own stays out of [_store]
/// (fetch status → `channel_health`). Of group handshakes it writes what is
/// left to do; `GroupService` works off the join answers.
class MessageSyncService {
  final RedPandaClient _client;
  final MessageRepository _messages;
  final OutboundHandleRepository _outboundHandles;
  final AppDatabase _db;
  final GroupRepository _groups;
  final OutboxService _outbox;

  final _overflowController = StreamController<OhMailboxUpdate>.broadcast();
  final _newMessageController = StreamController<NewMessage>.broadcast();
  StreamSubscription<StateUpdate>? _stateSub;
  StreamSubscription<String?>? _ownNameSub;
  StreamSubscription<List<String>>? _conversationIdsSub;

  /// Channel ids already handed to the network worker in this app run (T111).
  /// Guards the watcher below so a channel is restored once, not on every
  /// write to the `Channels` table (the ratchet state is written per message).
  final Set<String> _registeredChannelIds = {};

  /// Contacts being removed: nothing registers them meanwhile.
  final Set<String> _removing = {};

  /// The ONE persistence chain (T110): every state update is written in
  /// emission order. Replaces the four per-kind future chains (ratchet,
  /// garlic, node scores, group state) and the fire-and-forget writes for
  /// mailbox/own-OH/counterpart-OH/ACK updates — a slow earlier write can no longer
  /// be overtaken by a newer one, within a kind or across kinds.
  ///
  /// Deliberate trade-off: this also serializes writes that used to run
  /// concurrently (an ACK for channel A now queues behind a garlic snapshot
  /// for channel B). That costs little in practice — all handlers share ONE
  /// Drift connection, and the garlic/node-score handlers already held it
  /// exclusively inside a transaction — and it buys the ordering guarantee
  /// that the four separate chains could not give across kinds. If a slow
  /// write ever does hold up unrelated UI state, split this per aggregate
  /// (channel id), not back into per-kind chains.
  Future<void> _persistPending = Future.value();

  late final _cryptoState = CryptoStateStore(_client, _db);
  late final _ways = MessageWayRepository(_db);

  MessageSyncService(
    this._client,
    this._messages,
    this._outboundHandles,
    this._db,
    this._groups,
    this._outbox, {
    this.dismissInvite,
    this.onContactRemoved,
    this.pairing,
    this.signs,
    this.pictures,
    this.restoreGroups,
    this.onJoinAnswer,
    this.firstRetry = const Duration(seconds: 1),
  });

  /// Told the group once a join answer for it is stored.
  final void Function(String groupId)? onJoinAnswer;

  /// The first pause before a batch which could not be written is tried again.
  final Duration firstRetry;

  /// Ends the pause between two tries.
  Completer<void> _wake = Completer();
  bool _stopped = false;

  /// Registers the persisted groups and returns what may follow the restore.
  final Future<Future<void> Function()> Function()? restoreGroups;

  /// The signs between contacts; it writes what a received one changes.
  final SignService? signs;

  /// The pictures being received; it writes their pieces and references.
  final PictureService? pictures;

  /// The comparison of words; its steps follow what is written here.
  final PairingService? pairing;

  /// Drops an invite of a removed contact, as dismissing it does.
  final Future<void> Function(String groupId)? dismissInvite;

  /// Drops what the UI keeps about a removed contact.
  final void Function(String conversationId)? onContactRemoved;

  /// Mailbox overflow warnings; the chat UI surfaces these to the user.
  Stream<OhMailboxUpdate> get overflowEvents => _overflowController.stream;

  /// Incoming messages that were stored for the first time (not a
  /// re-delivery), for the in-app strip. Carries the text: do not log it.
  Stream<NewMessage> get newMessages => _newMessageController.stream;

  /// Hands the stored crypto state to the client; see [CryptoStateStore].
  Future<void> restoreCryptoState() => _cryptoState.restore();

  /// Ends the retries of [restoreCryptoState].
  void disposeCryptoState() => _cryptoState.dispose();

  void start() {
    _stopped = false;
    // At the start and on every change, from the settings or the first start.
    _ownNameSub ??= ProfileRepository(_db).watchOwnName().distinct().listen((
      name,
    ) {
      final own = limitOwnName(name ?? '');
      _client.setOwnName(own.isEmpty ? null : own);
    });
    // ONE subscription for every state change; the dispatch below decides
    // what a given update persists. A new state event costs one `case` here
    // and nothing anywhere else in the isolate/protocol/facade plumbing.
    _stateSub ??= _client.stateUpdates.listen((update) {
      _persistPending = _persistPending
          .then(
            (_) => update is ReceivedBatch
                ? _persistBatch(update)
                : _persist(update),
          )
          .catchError(
            (Object e) => debugPrint(
              'MessageSyncService: failed to persist '
              '${update.runtimeType}: ${e.runtimeType}',
            ),
          );
    });
    // T111: a channel row is the trigger to hand the channel to the worker —
    // not whichever screen happened to create it. Before, `chat_screen.build`
    // registered the keys, so "is this channel live?" depended on the user
    // opening the chat; anything that adds a row another way (the duo-E2E
    // harness used to join straight through the repository, and a future
    // deep link or import would too) silently ended up with a channel the
    // worker has no key for. The watcher makes it a property of the DATA instead.
    _conversationIdsSub ??= _db
        .select(_db.channels)
        .map((c) => c.conversationId)
        .watch()
        .listen((ids) {
          for (final id in ids) {
            // Claim the id BEFORE the async restore so a burst of writes
            // cannot start two restores for the same channel.
            if (!_registeredChannelIds.add(id)) continue;
            unawaited(
              registerChannel(id).catchError((Object e) {
                // Un-claim so the next write to the table retries instead of
                // leaving a channel the worker has no key for.
                _registeredChannelIds.remove(id);
                debugPrint(
                  'MessageSyncService: failed to register channel $id: $e',
                );
              }),
            );
          }
        });
  }

  /// Applies one state update to the local database. Runs inside
  /// [_persistPending], so writes never interleave and a failure cannot break
  /// the chain.
  Future<void> _persist(StateUpdate update) async {
    try {
      await (await _store(update))?.call();
    } catch (_) {
      await _onUnwritten(update);
      rethrow;
    }
  }

  /// The client holds the new mailboxes already, so the channel's waiting
  /// messages are sendable even if the write failed.
  Future<void> _onUnwritten(StateUpdate update) async {
    if (update is CounterpartOhUpdate) {
      await _outbox.onCounterpartOhUpdate(update);
    }
  }

  /// The single dispatch point of the persistence channel: writes [update] to
  /// the database and nothing else, and returns what follows from it, to be
  /// run once the write is committed.
  Future<Future<void> Function()?> _store(StateUpdate update) async {
    switch (update) {
      case DecryptedMessage():
        return _storeMessage(update);
      case OhMailboxUpdate():
        await storeMailboxUpdate(update);
        return () async => _reportOverflow(update);
      case RatchetStateUpdate():
        await handleRatchetStateUpdate(update);
        return () async => pairing?.onRatchetState(update.channelId);
      case ContactNameUpdate():
        await DriftChannelRepository(
          _db,
        ).takeContactName(update.channelId, update.name);
      case SignReceived():
        return signs?.store(update);
      case PicturePieceReceived():
        return pictures?.store(update);
      case MailboxDrained():
        return () async => pictures?.drained(update);
      case PictureReportReceived():
        return pictures?.storeReport(update);
      case PairingReceived():
        return () async => pairing?.onReceived(update);
      case GarlicSessionUpdate():
        await handleGarlicSessionUpdate(update);
      case RoutingAckUpdate():
        // T112: delivery lifecycle transitions belong to the outbox.
        return () async {
          await _outbox.onRoutingAck(update);
          // The pieces of a picture go once its message is in a mailbox.
          pictures?.advance();
        };
      case ChannelAckUpdate():
        return () async {
          if (await _outbox.onChannelAck(update)) {
            await pairing?.onSignOfLife(update.channelId);
          }
          pictures?.advance();
          await _ways.dropOldAttempts(update.channelId, update.messageIdHex);
        };
      case MessageWaysUpdate():
        await _ways.storeAttempt(update);
      case MessageWayResult():
        await _ways.storeResult(update);
      case NodeScoreUpdate():
        await handleNodeScores(update.scores);
      case OwnOhSetUpdate():
        await handleOhRegistrationUpdate(update);
      case OwnOhRemovedUpdate():
        await _outboundHandles.delete(HEX.encode(update.ohId));
      case CounterpartOhUpdate():
        // One write: a mailbox set which is known is not reported again.
        await _db.transaction(() async {
          await handleCounterpartOhUpdate(update);
          await _ways.requeueAbandoned(update.channelId, {
            for (final d in update.descriptors) HEX.encode(d.handleId),
          }, now: _outbox.now());
        });
        return () async {
          await _outbox.onCounterpartOhUpdate(update);
          await pairing?.onContactMailbox(update.channelId);
        };
      case GroupStateUpdate():
        final announce = await _groups.storeStateUpdate(update);
        return () async => announce?.call();
      case GroupHandshakeEvent():
        if (await _groups.storeHandshake(
          update,
          isForgotten: _outboundHandles.isForgotten,
        )) {
          return () async => onJoinAnswer?.call(update.groupIdHex);
        }
      case PolicyStoreRequest():
        await _cryptoState.storePolicy(update);
      case BundleCacheUpdate():
        await _cryptoState.storeBundles(update);
      // Not persisted here: status for display only.
      case OhFetchStatus():
      case CryptoPolicyStatus():
      // Consumed by the isolate client's worker-restore projection (TD117); it
      // never needs to outlive the app.
      case RendezvousStateUpdate():
        break;
      default:
        debugPrint('MessageSyncService: ${update.runtimeType} not stored');
    }
    return null;
  }

  /// Writes [batch] in one transaction and tells the client, which confirms it
  /// to partner and node only then. A full or locked storage is tried again
  /// for as long as it takes; nothing is fetched meanwhile.
  Future<void> _persistBatch(ReceivedBatch batch) async {
    // Only the newest state of a group counts.
    final groups = {
      for (final u in batch.updates.whereType<GroupStateUpdate>()) u.groupId: u,
    };
    final updates = [
      for (final u in batch.updates)
        if (u is! GroupStateUpdate || identical(groups[u.groupId], u)) u,
    ];
    var pause = firstRetry;
    var failures = 0;
    // A removed contact takes its batch with it.
    while (!_removing.contains(batch.channelId)) {
      final follows = <Future<void> Function()>[];
      final notStored = <String>{};
      try {
        await _db.transaction(() async {
          for (final update in updates) {
            try {
              // a savepoint of its own
              final follow = await _db.transaction(() => _store(update));
              if (follow != null) follows.add(follow);
            } catch (e) {
              // Only a message, a handshake, a name, a sign, a picture piece
              // or report, or what is shown of a way can be left out: a
              // state that is missing would not fit what is stored beyond it.
              if (update is! DecryptedMessage &&
                      update is! GroupHandshakeEvent &&
                      update is! ContactNameUpdate &&
                      update is! SignReceived &&
                      update is! PicturePieceReceived &&
                      update is! PictureReportReceived &&
                      update is! MessageWaysUpdate &&
                      update is! MessageWayResult ||
                  isStorageError(e)) {
                rethrow;
              }
              debugPrint(
                'MessageSyncService: ${update.runtimeType} left out '
                '(${e.runtimeType})',
              );
              if (update is DecryptedMessage) notStored.add(update.id);
            }
          }
          // Also of a state a later one replaces: who was listed and then
          // removed is not added again.
          for (final state in batch.updates.whereType<GroupStateUpdate>()) {
            await _groups.forgetAnswered(state);
          }
        });
      } catch (e) {
        debugPrint('MessageSyncService: batch not stored (${e.runtimeType})');
        if (isStorageError(e)) {
          if (_wake.isCompleted) _wake = Completer();
          final timer = Timer(pause, _wakeUp);
          await _wake.future;
          timer.cancel();
          if (_stopped) return;
          if (pause < const Duration(seconds: 60)) pause *= 2;
          continue;
        }
        if (++failures < 3) continue;
        _client.confirmReceived(batch.id, stored: false);
        for (final update in updates) {
          await _onUnwritten(update);
        }
        return;
      }
      // Before what follows: nothing there may wait for a fetch.
      _client.confirmReceived(batch.id, notStored: notStored);
      for (final follow in follows) {
        try {
          await follow();
        } catch (e) {
          debugPrint('MessageSyncService: follow-up (${e.runtimeType})');
        }
      }
      return;
    }
  }

  void _wakeUp() {
    if (!_wake.isCompleted) _wake.complete();
  }

  Future<void> stop() async {
    _stopped = true;
    _wakeUp();
    disposeCryptoState();
    // What is already on its way to the listener is still written.
    await Future<void>.value();
    await _stateSub?.cancel();
    await _ownNameSub?.cancel();
    await _conversationIdsSub?.cancel();
    _stateSub = null;
    _ownNameSub = null;
    _conversationIdsSub = null;
    // Drain what is still queued: the subscriptions are gone, so no new link
    // can be appended, and callers (tests, app teardown) may close the
    // database right after stop() — a write still in flight would then fail.
    // Safe to await: every link carries its own catchError, so the chain
    // never completes with an error.
    await _persistPending;
  }

  /// Removes the 1:1 contact [conversationId] with everything stored for it;
  /// groups shared with the contact stay.
  ///
  /// The network client forgets the channel first. The rows go in the
  /// persistence chain, behind what it reported before, so that none of that
  /// can reach a channel added again under the same id.
  Future<void> removeContact(String conversationId) async {
    _removing.add(conversationId);
    _wakeUp();
    var invitedTo = <String>[];
    try {
      try {
        await _client.removeChannel(conversationId);
      } on TimeoutException {
        // The client no longer counts the channel as its own and the worker
        // drops it when it gets there.
        debugPrint('MessageSyncService: no answer to a channel removal');
      }
      final deleted = _persistPending.then((_) async {
        try {
          invitedTo = await _delete(conversationId);
        } catch (_) {
          // In the chain: behind it, the row holds the newest state.
          await _giveBack(conversationId);
          rethrow;
        }
      });
      _persistPending = deleted.catchError((Object _) {});
      await deleted;
    } finally {
      _removing.remove(conversationId);
    }
    onContactRemoved?.call(conversationId);
    for (final groupId in invitedTo) {
      try {
        await dismissInvite?.call(groupId);
      } catch (e) {
        debugPrint('Dropping an invite failed (${e.runtimeType})');
      }
    }
  }

  /// Hands a channel whose rows could not be deleted to the client again.
  Future<void> _giveBack(String id) async {
    _removing.remove(id);
    _registeredChannelIds.remove(id);
    try {
      await registerChannel(id);
      for (final row in await _outboundHandles.getValidAndRecentlyExpired()) {
        if (row.conversationId != id) continue;
        await _client.restoreOutboundHandle(
          await _outboundHandles.toRegistration(row),
        );
      }
    } catch (e) {
      debugPrint('Restoring the channel failed (${e.runtimeType})');
    }
  }

  /// Returns the groups the contact had invited to.
  Future<List<String>> _delete(String id) async {
    var invitedTo = <String>[];
    var files = <String>[];
    _messages.noteRemoved(id);
    await _outboundHandles.forgetConversation(
      id,
      alsoDelete: () async {
        final invites = await (_db.select(
          _db.groupInvites,
        )..where((t) => t.conversationId.equals(id))).get();
        invitedTo = [for (final invite in invites) invite.groupId];
        files = await pictures?.deleteChat(id) ?? const [];
        await (_db.delete(
          _db.messages,
        )..where((t) => t.conversationId.equals(id))).go();
        await (_db.delete(
          _db.messageReceipts,
        )..where((t) => t.conversationId.equals(id))).go();
        await (_db.delete(
          _db.messageWays,
        )..where((t) => t.conversationId.equals(id))).go();
        await (_db.delete(
          _db.chainCounters,
        )..where((t) => t.conversationId.equals(id))).go();
        await (_db.delete(
          _db.reactions,
        )..where((t) => t.conversationId.equals(id))).go();
        await (_db.delete(
          _db.sessionTags,
        )..where((t) => t.conversationId.equals(id))).go();
        await (_db.delete(
          _db.chatStates,
        )..where((t) => t.conversationId.equals(id))).go();
        await (_db.delete(
          _db.contactSigns,
        )..where((t) => t.conversationId.equals(id))).go();
        await (_db.delete(
          _db.groupInvites,
        )..where((t) => t.conversationId.equals(id))).go();
        await (_db.delete(
          _db.unsentInvites,
        )..where((t) => t.conversationId.equals(id))).go();
        await (_db.delete(
          _db.joinAnswers,
        )..where((t) => t.conversationId.equals(id))).go();
        await (_db.delete(
          _db.channels,
        )..where((t) => t.conversationId.equals(id))).go();
        return true;
      },
    );
    _outbox.forgetConversation(id);
    pairing?.forgetConversation(id);
    signs?.forget(id);
    await pictures?.forget(id, files);
    _registeredChannelIds.remove(id);
    return invitedTo;
  }

  Future<bool> _hasChannel(String id) async =>
      await (_db.select(
        _db.channels,
      )..where((c) => c.conversationId.equals(id))).getSingleOrNull() !=
      null;

  /// Persists a fetched message unless it was already stored (dedup via
  /// network-level message id — covers re-deliveries after failed AckFetch).
  Future<void> handleIncomingMessage(DecryptedMessage msg) async =>
      (await _storeMessage(msg))?.call();

  Future<Future<void> Function()?> _storeMessage(DecryptedMessage msg) async {
    final conversationId = msg.channelId;
    if (conversationId == null) {
      // Without a channel association the message cannot be shown anywhere.
      return null;
    }
    if (msg.body.reaction case final reaction?) {
      return _storeReaction(msg, conversationId, reaction);
    }
    var stored = false;
    await _db.transaction(() async {
      // T251: a group message can still be on its way when the group is left.
      if (msg.senderMemberIdHex != null
          ? !await _groups.isGroup(conversationId)
          // nor is anything of a removed contact
          : !await _hasChannel(conversationId)) {
        return;
      }
      final arrivedAt = _messages.now();
      stored = await _messages.insertIncomingIfNew(
        messageId: msg.id,
        conversationId: conversationId,
        body: msg.body,
        timestamp: dateFromMs(
          placedAtMs(
            sentAtMs: msg.sentAtMs,
            nowMs: arrivedAt.millisecondsSinceEpoch,
          ),
        ),
        arrivedAt: arrivedAt,
        // MS08: group messages carry their authenticated sender; null for 1:1
        // messages, whose author is the counterpart (T143).
        senderMemberId: msg.senderMemberIdHex,
      );
      final picture = msg.body.picture;
      if (stored &&
          msg.senderMemberIdHex == null &&
          msg.id.isNotEmpty &&
          picture != null) {
        try {
          // a savepoint of its own
          await pictures?.addReference(conversationId, msg.id, picture);
        } catch (e) {
          // The message is kept, without its picture.
          if (isStorageError(e)) rethrow;
          debugPrint('MessageSyncService: picture left out (${e.runtimeType})');
        }
      }
    });
    if (!stored) return null;
    // After the commit, so the strip never announces a row that rolled back.
    return () async {
      if (!_newMessageController.isClosed) {
        _newMessageController.add(
          NewMessage(
            conversationId: conversationId,
            body: msg.body,
            senderMemberId: msg.senderMemberIdHex,
          ),
        );
      }
      await _outbox.onMessageFrom(
        conversationId,
        memberId: msg.senderMemberIdHex,
      );
      await pairing?.onSignOfLife(conversationId);
      if (msg.body.picture != null) pictures?.advance();
    };
  }

  /// A reaction is no chat message: nothing is announced of it. A new one is
  /// a sign of life, a second copy is not.
  Future<Future<void> Function()?> _storeReaction(
    DecryptedMessage msg,
    String conversationId,
    Reaction reaction,
  ) async {
    final target = reaction.target;
    final kind = reaction.kind;
    final sentAtMs = msg.sentAtMs;
    if (target == null ||
        kind == null ||
        sentAtMs == null ||
        sentAtMs <= 0 ||
        !Reaction.isMessageId(msg.id)) {
      return null;
    }
    final sender = msg.senderMemberIdHex;
    final stored = await _db.transaction(() async {
      if (sender != null
          ? !await _groups.isGroup(conversationId)
          : !await _hasChannel(conversationId)) {
        return false;
      }
      final message = await _messages.getByNetworkId(conversationId, target);
      if (message != null && !MessageType.isFromPerson(message.type)) {
        return false;
      }
      return ReactionRepository(_db).storeIncoming(
        ReactionRow(
          conversationId: conversationId,
          targetId: target,
          memberId: sender ?? '',
          kind: kind.index,
          sentAtMs: sentAtMs,
          reactionId: msg.id,
          arrivedAt: _messages.now(),
        ),
        targetKnown: message != null,
      );
    });
    if (!stored) return null;
    return () => _outbox.onMessageFrom(conversationId, memberId: sender);
  }

  /// Persists cursor/expiry after fetches and renewals; forwards overflow.
  Future<void> handleMailboxUpdate(OhMailboxUpdate update) async {
    await storeMailboxUpdate(update);
    _reportOverflow(update);
  }

  @visibleForTesting
  Future<void> storeMailboxUpdate(OhMailboxUpdate update) async {
    final ohIdHex = HEX.encode(update.ohId);
    await _outboundHandles.updateCursor(ohIdHex, update.lastCursor);
    await _outboundHandles.updateExpiry(
      ohIdHex,
      dateFromMs(update.expiresAtMs),
    );
  }

  void _reportOverflow(OhMailboxUpdate update) {
    if (update.mailboxOverflow && !_overflowController.isClosed) {
      _overflowController.add(update);
    }
  }

  /// Syncs the channel's persisted own-OH rows to the current set (T42
  /// multi-OH) so the redundancy top-up and failover replacements survive an
  /// app restart. Dead mailboxes are dropped, new ones added.
  Future<void> handleOhRegistrationUpdate(OwnOhSetUpdate update) async {
    // [OwnOhSetUpdate.handles] is never empty by contract; the guard stays
    // because the alternative reading of an empty set here would be
    // destructive (delete every persisted mailbox row of the channel).
    if (update.handles.isEmpty) return;
    final conversationId = update.channelId;
    if (conversationId == null) return;
    await _db.transaction(() async {
      if (!await _hasChannel(conversationId) &&
          !await _groups.isGroup(conversationId)) {
        return;
      }
      await _outboundHandles.replaceAllForConversation(
        conversationId,
        update.handles,
      );
    });
  }

  /// Persists the partner's full mailbox set announced in-band via `oh_update`
  /// (T42 multi-OH) so the deposit fan-out keeps reaching every mailbox after
  /// a restart. The primary (first) also feeds the single-target columns.
  Future<void> handleCounterpartOhUpdate(CounterpartOhUpdate update) async {
    if (update.descriptors.isEmpty) return;
    await (_db.update(_db.channels)
          ..where((c) => c.conversationId.equals(update.channelId)))
        .write(counterpartOhColumns(update.descriptors));
  }

  /// Persists advanced ratchet state (MS03b) so the channel ratchet
  /// survives app restarts. On-device only — `ratchetState` never travels
  /// in the QR code or any off-device backup.
  Future<void> handleRatchetStateUpdate(RatchetStateUpdate update) async {
    await (_db.update(_db.channels)
          ..where((c) => c.conversationId.equals(update.channelId)))
        .write(ChannelsCompanion(ratchetState: Value(update.stateJson)));
  }

  /// Persists a reverse-garlic session snapshot (MS05): replaces the
  /// channel's outstanding session tags and pending RGB. On-device only —
  /// like the ratchet state, this never leaves the device.
  Future<void> handleGarlicSessionUpdate(GarlicSessionUpdate update) async {
    await _db.transaction(() async {
      if (!await _hasChannel(update.channelId)) return;
      await (_db.delete(
        _db.sessionTags,
      )..where((t) => t.conversationId.equals(update.channelId))).go();
      for (final entry in update.sessionTags.entries) {
        await _db
            .into(_db.sessionTags)
            .insert(
              SessionTagsCompanion.insert(
                tag: entry.key,
                conversationId: update.channelId,
                createdAt: DateTime.fromMillisecondsSinceEpoch(entry.value),
              ),
              mode: InsertMode.insertOrReplace,
            );
      }
      await (_db.update(_db.channels)
            ..where((c) => c.conversationId.equals(update.channelId)))
          .write(ChannelsCompanion(pendingRgb: Value(update.pendingRgbHex)));
    });
  }

  /// Persists a node-score snapshot (MS06) so hop selection keeps its
  /// R-ACK history across app restarts.
  Future<void> handleNodeScores(List<NodeScore> scores) async {
    await _db.transaction(() async {
      for (final score in scores) {
        await _db
            .into(_db.nodeScores)
            .insert(
              NodeScoresCompanion.insert(
                nodeId: score.nodeIdHex,
                successCount: Value(score.successCount),
                failureCount: Value(score.failureCount),
                avgLatencyMs: Value(score.avgLatencyMs),
                lastUpdated: Value(
                  DateTime.fromMillisecondsSinceEpoch(score.lastUpdatedMs),
                ),
              ),
              mode: InsertMode.insertOrReplace,
            );
      }
    });
  }

  /// Restores channel keys, groups and persisted OH registrations into the
  /// network client so polling resumes from the persisted cursor after a restart.
  ///
  /// One of the two callers of [_registerChannel] — see [registerChannel].
  ///
  /// T234: the client adds and moves no mailbox between the two restore
  /// calls, and the channel and mailbox rows are read before the first channel
  /// is handed over. The groups come before the mailboxes: what a mailbox
  /// holds can only be read once its channel or group is known.
  Future<void> restorePersistedState() async {
    Future<void> Function()? afterGroups;
    _client.beginStateRestore();
    try {
      // T251: before the mailboxes are read. A failure costs only the
      // clean-up.
      try {
        await _outboundHandles.forgetUnowned();
      } catch (e) {
        debugPrint('MessageSyncService: mailbox clean-up failed: $e');
      }
      final channels = await _db.select(_db.channels).get();
      final allTags = await _db.select(_db.sessionTags).get();
      final registrations = <OHRegistration>[];
      for (final handle
          in await _outboundHandles.getValidAndRecentlyExpired()) {
        try {
          registrations.add(await _outboundHandles.toRegistration(handle));
        } catch (e) {
          debugPrint('Skipping an unreadable mailbox row: $e');
        }
      }

      for (final channel in channels) {
        await _checkRatchet(channel);
      }
      for (final channel in channels) {
        try {
          _registerChannel(channel, {
            for (final tag in allTags)
              if (tag.conversationId == channel.conversationId)
                tag.tag: tag.createdAt.millisecondsSinceEpoch,
          });
        } catch (e) {
          // Holds back neither the other channels nor the groups.
          debugPrint('Skipping an unreadable channel row (${e.runtimeType})');
        }
      }
      try {
        afterGroups = await restoreGroups?.call();
      } catch (e) {
        debugPrint(
          'MessageSyncService: groups not restored (${e.runtimeType})',
        );
      }
      // All started before the first is awaited: they keep their order and
      // none waits for another.
      await Future.wait([
        for (final registration in registrations)
          _client.restoreOutboundHandle(registration),
      ]);
    } finally {
      _client.completeStateRestore();
      try {
        await afterGroups?.call();
      } catch (e) {
        debugPrint('MessageSyncService: group follow-up: ${e.runtimeType}');
      }
    }

    // MS06: feed persisted node scores back into the hop selection.
    final scores = await _db.select(_db.nodeScores).get();
    if (scores.isNotEmpty) {
      _client.restoreNodeScores([
        for (final score in scores)
          NodeScore(
            nodeIdHex: score.nodeId,
            successCount: score.successCount,
            failureCount: score.failureCount,
            avgLatencyMs: score.avgLatencyMs,
            lastUpdatedMs: score.lastUpdated?.millisecondsSinceEpoch ?? 0,
          ),
      ]);
    }
  }

  /// Hands ONE channel's persisted state to the network worker (T111).
  ///
  /// Call this whenever a channel becomes relevant to the network layer that
  /// was not there at [restorePersistedState] time — i.e. right after
  /// creating or joining one. Both paths funnel into [_registerChannel], so
  /// the worker is never handed a SUBSET of a channel's state: the chat
  /// screen used to re-register from `build()` without the garlic session and
  /// display name, which the worker-respawn projection then cached as the
  /// channel's entire state (the H8 bug class).
  ///
  /// The worker is authoritative — it adopts this snapshot only for a channel
  /// it does not know yet — so calling this more than once is harmless.
  Future<void> registerChannel(String conversationId) async {
    final channel = await (_db.select(
      _db.channels,
    )..where((c) => c.conversationId.equals(conversationId))).getSingleOrNull();
    if (channel == null) return;
    final tags = await (_db.select(
      _db.sessionTags,
    )..where((t) => t.conversationId.equals(conversationId))).get();
    await _checkRatchet(channel);
    _registerChannel(channel, {
      for (final tag in tags) tag.tag: tag.createdAt.millisecondsSinceEpoch,
    });
    await pairing?.nudge(conversationId);
  }

  /// Before the client gets an unreadable ratchet, which it replaces.
  Future<void> _checkRatchet(ChannelRow channel) async {
    final service = pairing;
    // no pause for a readable one
    if (service == null || service.isReadable(channel)) return;
    try {
      await service.failUnreadable(channel.conversationId);
    } catch (e) {
      debugPrint('MessageSyncService: comparison not ended (${e.runtimeType})');
    }
  }

  /// The ONE place that translates a persisted channel row into the network
  /// worker's restore call — with the COMPLETE argument set. Anything that
  /// registers a channel with fewer arguments is a bug, not an optimization.
  void _registerChannel(ChannelRow channel, Map<String, int> sessionTags) {
    if (_removing.contains(channel.conversationId)) return;
    _registeredChannelIds.add(channel.conversationId);
    // T234: with the auth key also for rows that only have the single-target
    // columns; it tells the client which form the mailbox has.
    final counterparts = knownCounterpartMailboxes(channel);
    _client.addChannelKeys(
      channel.conversationId,
      HEX.decode(channel.encryptionKey),
      // T44: the channel secret enables the rendezvous DHT layer.
      channelSecret: channel.channelSecret != null
          ? HEX.decode(channel.channelSecret!)
          : null,
      counterpartOhId: channel.counterpartOhId != null
          ? HEX.decode(channel.counterpartOhId!)
          : null,
      counterpartOhEndpoint: channel.counterpartOhEndpoint,
      // T42: restore the full persisted counterpart OH set so the deposit fan-out
      // survives a restart (the partner only re-announces on change).
      counterpartOhSet: counterparts.isEmpty ? null : counterparts,
      // The creator is the device holding the channel auth private key;
      // a device that joined via QR code holds only the public key.
      isChannelCreator: channel.authPrivateKey != null,
      ratchetState: channel.ratchetState,
      sessionTags: sessionTags.isEmpty ? null : sessionTags,
      pendingRgbHex: channel.pendingRgb,
    );
  }

  Future<void> dispose() async {
    await stop();
    await _overflowController.close();
    await _newMessageController.close();
  }
}

/// A message that was just stored for the first time.
class NewMessage {
  final String conversationId;
  final MessageBody body;

  /// Hex member id for a group message, null in 1:1 chats.
  final String? senderMemberId;

  const NewMessage({
    required this.conversationId,
    required this.body,
    this.senderMemberId,
  });
}

final messageSyncServiceProvider = Provider<MessageSyncService>((ref) {
  final service = MessageSyncService(
    ref.watch(redPandaClientProvider),
    ref.watch(messageRepositoryProvider),
    ref.watch(outboundHandleRepositoryProvider),
    ref.watch(dbProvider),
    ref.watch(groupRepositoryProvider),
    ref.watch(outboxServiceProvider),
    pairing: ref.watch(pairingServiceProvider),
    signs: ref.watch(signServiceProvider),
    pictures: ref.watch(pictureServiceProvider),
    restoreGroups: () =>
        ref.read(groupServiceProvider).registerPersistedGroups(),
    onJoinAnswer: (groupId) =>
        ref.read(groupServiceProvider).onJoinAnswer(groupId),
    dismissInvite: (groupId) =>
        ref.read(groupServiceProvider).dismissInvite(groupId),
    onContactRemoved: (id) =>
        ref.read(channelFetchInfoProvider.notifier).forget(id),
  );
  ref.onDispose(service.disposeCryptoState);
  return service;
});

/// Messages stored for the first time, for the in-app strip.
final newMessagesProvider = Provider<Stream<NewMessage>>((ref) {
  return ref.watch(messageSyncServiceProvider).newMessages;
});

/// Mailbox overflow warnings for the UI.
final mailboxOverflowProvider = StreamProvider<OhMailboxUpdate>((ref) {
  return ref.watch(messageSyncServiceProvider).overflowEvents;
});
