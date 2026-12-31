import 'dart:async';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/contact_name_update.dart';
import 'package:redpanda_light_client/src/domain/counterpart_oh_update.dart';
import 'package:redpanda_light_client/src/domain/decrypted_message.dart';
import 'package:redpanda_light_client/src/domain/garlic_session_update.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/oh_mailbox_update.dart';
import 'package:redpanda_light_client/src/domain/pairing_received.dart';
import 'package:redpanda_light_client/src/domain/picture_updates.dart';
import 'package:redpanda_light_client/src/domain/received_batch.dart';
import 'package:redpanda_light_client/src/domain/rendezvous_state_update.dart';
import 'package:redpanda_light_client/src/domain/routing_ack.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'package:redpanda_light_client/src/domain/sign_received.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';

/// The batches of a client whose app says when it has stored them.
///
/// Per chat at most one batch waits for the answer; what the chat reports
/// meanwhile collects in the next one.
///
/// A batch the app could not store blocks its chat until a restart: the client
/// has moved its keys and cursor past what the database holds. So the chat is
/// neither fetched, confirmed nor sent from, and none of its state is reported
/// any more. After the restart the node hands the same items out again.
class ReceivedBatches {
  ReceivedBatches(this._publish);

  final void Function(StateUpdate) _publish;

  /// Off without an app: everything is reported and confirmed at once.
  bool enabled = false;

  final Map<String, OpenBatch> _open = {};
  final Map<String, OpenBatch> _sent = {};
  final Set<String> _blocked = {};
  bool _closed = false;

  bool isBlocked(String? channelId) => _blocked.contains(channelId);

  void add(StateUpdate update) {
    final id = _channelOf(update);
    if (id == null) return _publish(update);
    if (_blocked.contains(id) && !_harmless(update)) return;
    final batch = _open[id] ?? (_sent.containsKey(id) ? _newBatch(id) : null);
    if (batch == null) return _publish(update);
    batch._updates.add(update);
  }

  /// What a blocked chat still reports: the list of own mailboxes, whose
  /// cursors are the stored ones or 0, and a cursor back at the start. Neither
  /// skips an item which is not stored.
  static bool _harmless(StateUpdate update) =>
      update is OwnOhSetUpdate ||
      update is OwnOhRemovedUpdate ||
      update is OhMailboxUpdate && update.lastCursor == 0;

  /// Opens the batch of [channelId], or joins it, until [release].
  Hold hold(String? channelId) {
    if (!enabled || channelId == null) return const NoApp();
    if (_blocked.contains(channelId)) return const Blocked();
    return (_open[channelId] ?? _newBatch(channelId)).._holders += 1;
  }

  void release(OpenBatch batch) {
    batch._holders--;
    _flush(batch.channelId);
  }

  void answer(
    String batchId, {
    required bool stored,
    required Set<String> notStored,
  }) {
    final batch = _sent.values.where((b) => b.id == batchId).firstOrNull;
    if (batch == null) return;
    final channelId = batch.channelId;
    _sent.remove(channelId);
    if (stored) {
      batch._finish(notStored);
    } else {
      _blocked.add(channelId);
      // What collected since is as far beyond the database.
      _open.remove(channelId)?._reject();
      batch._reject();
    }
    _flush(channelId);
  }

  /// Runs [encrypt] once nothing received for [channelId] is unstored, with no
  /// gap between the check and the call. A state which is not stored must not
  /// leave the device: after a crash the partner could not be read any more.
  Future<T> whenStored<T>(
    String channelId,
    Future<T> Function() encrypt,
  ) async {
    while (true) {
      if (_closed || _blocked.contains(channelId)) {
        throw DepositException('received data of this chat is not stored');
      }
      final batch = _sent[channelId] ?? _open[channelId];
      if (batch == null) return encrypt();
      await batch.done;
    }
  }

  /// The chat is removed.
  void drop(String channelId) {
    _sent.remove(channelId)?._discard();
    _open.remove(channelId)?._discard();
    _blocked.remove(channelId);
  }

  /// Ends every wait; nothing is confirmed.
  void close() {
    // Without an app nothing waits, and nothing changes.
    _closed = enabled;
    for (final batch in [..._sent.values, ..._open.values]) {
      batch._discard();
    }
    _sent.clear();
    _open.clear();
  }

  OpenBatch _newBatch(String channelId) => _open[channelId] = OpenBatch._(
    crypto.random.bytes(16).map((b) => b.toRadixString(16)).join('-'),
    channelId,
  );

  void _flush(String channelId) {
    final batch = _open[channelId];
    if (batch == null || batch._holders > 0 || _sent.containsKey(channelId)) {
      return;
    }
    _open.remove(channelId);
    if (batch._updates.isEmpty) return batch._finish(const {});
    _sent[channelId] = batch;
    _publish(
      ReceivedBatch(
        id: batch.id,
        channelId: channelId,
        updates: List.of(batch._updates),
      ),
    );
  }

  static String? _channelOf(StateUpdate update) => switch (update) {
    RatchetStateUpdate(:final channelId) => channelId,
    GarlicSessionUpdate(:final channelId) => channelId,
    ChannelAckUpdate(:final channelId) => channelId,
    RoutingAckUpdate(:final channelId) => channelId,
    PairingReceived(:final channelId) => channelId,
    GroupHandshakeEvent(:final channelId) => channelId,
    CounterpartOhUpdate(:final channelId) => channelId,
    ContactNameUpdate(:final channelId) => channelId,
    OhMailboxUpdate(:final channelId) => channelId,
    OwnOhSetUpdate(:final channelId) => channelId,
    OwnOhRemovedUpdate(:final channelId) => channelId,
    RendezvousStateUpdate(:final channelId) => channelId,
    GroupStateUpdate(:final groupId) => groupId,
    DecryptedMessage(:final channelId) => channelId,
    SignReceived(:final conversationId) => conversationId,
    PicturePieceReceived(:final conversationId) => conversationId,
    PictureReportReceived(:final conversationId) => conversationId,
    MailboxDrained(:final conversationId) => conversationId,
    _ => null,
  };
}

/// What [ReceivedBatches.hold] gives.
sealed class Hold {
  const Hold();
}

/// Nothing to wait for: what follows from receiving runs at once.
final class NoApp extends Hold {
  const NoApp();
}

/// The chat is blocked: nothing of it may be taken or confirmed.
final class Blocked extends Hold {
  const Blocked();
}

/// A batch which is collected or waits for the answer.
final class OpenBatch extends Hold {
  OpenBatch._(this.id, this.channelId);

  final String id;
  final String channelId;
  final List<StateUpdate> _updates = [];
  final List<void Function(Set<String>)> _onStored = [];
  final List<void Function()> _onRejected = [];
  final Completer<void> _done = Completer();
  int _holders = 0;

  /// Once answered, or given up.
  Future<void> get done => _done.future;

  /// Runs with the ids of the messages the app left out.
  void onStored(void Function(Set<String> notStored) then) =>
      _onStored.add(then);

  void onRejected(void Function() then) => _onRejected.add(then);

  void _finish(Set<String> notStored) {
    for (final then in _onStored) {
      then(notStored);
    }
    _discard();
  }

  void _reject() {
    for (final then in _onRejected) {
      then();
    }
    _discard();
  }

  void _discard() {
    _onStored.clear();
    _onRejected.clear();
    _updates.clear();
    if (!_done.isCompleted) _done.complete();
  }
}
