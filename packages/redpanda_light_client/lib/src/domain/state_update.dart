import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/garlic/node_scorer.dart';

import 'package:redpanda_light_client/src/domain/received_batch.dart';

/// Base type of every one-way state change the network layer publishes to the
/// app layer — "this piece of state changed, persist and/or display it".
///
/// **One channel, not one per event.** All subtypes travel over the single
/// [RedPandaClient.stateUpdates] stream and cross the isolate boundary inside
/// the single `EventStateUpdate` message. Adding a new state event therefore
/// costs two touchpoints: declare the subtype (here or next to its domain
/// type) and emit it in the worker. There is no protocol class, no
/// `_handleEvent` branch, no facade stream and no isolate-client controller to
/// add — the transport is type-agnostic.
///
/// **What is NOT a state update** (deliberately kept off this channel):
/// - request/response pairs correlated by a request id (send, OH
///   registration, loopback self-test, channel doctor, group operations) —
///   they answer exactly one caller and complete a `Future`;
/// - connection/telemetry streams (status, peer count, peer stats) — they are
///   seeded "current value" streams, not a persistence feed.
///
/// Every subtype must be isolate-sendable, i.e. built from plain Dart objects
/// (no closures, ports or native resources).
abstract class StateUpdate {
  const StateUpdate();

  /// The channel or group this must be stored for before anything received is
  /// confirmed (see [ReceivedBatch]); null if it belongs to none.
  ///
  /// Without a default, so that the compiler asks every new subtype.
  String? get batchChannelId;
}

/// Typed views on the single state channel.
extension StateUpdateStream on Stream<StateUpdate> {
  /// The [T]-typed projection of this channel; every other update is dropped.
  ///
  /// Replaces the former per-event streams — `client.stateUpdates.of<
  /// RatchetStateUpdate>()` is exactly what `client.ratchetStateUpdates` was,
  /// but costs nothing per new event type.
  ///
  /// A [ReceivedBatch] is unpacked, so whoever reads one type sees no batch.
  Stream<T> of<T extends StateUpdate>() => expand(
    (u) => u is T
        ? [u]
        : u is ReceivedBatch
        ? u.updates.whereType<T>()
        : <T>[],
  );
}

/// R-ACK-based node reliability snapshot (MS06), emitted whenever a score
/// changed so the app layer can persist it into `node_scores`.
class NodeScoreUpdate extends StateUpdate {
  final List<NodeScore> scores;
  const NodeScoreUpdate(this.scores);

  @override
  // About nodes, not about a chat.
  String? get batchChannelId => null;
}

/// A channel's current own-OH SET after a change (T21 failover / T42
/// redundancy top-up), so the app layer can sync its persisted rows to
/// exactly this set.
///
/// [OHRegistration] is isolate-sendable (its keypair holds only the 32-byte
/// Ed25519 seed and verify key), so the set travels as-is.
class OwnOhSetUpdate extends StateUpdate {
  /// Channel the set belongs to; null only for handles without a channel.
  final String? channelId;

  /// The complete current own-OH set of [channelId]. Never empty: the set is
  /// a REPLACEMENT instruction, and "this channel has no mailbox any more" is
  /// not a state the app can act on today, so the producer suppresses it
  /// rather than have every consumer invent its own interpretation.
  final List<OHRegistration> handles;

  const OwnOhSetUpdate({required this.channelId, required this.handles});

  @override
  String? get batchChannelId => channelId;
}

/// One own mailbox was given up (it expired, or its host does not have it any
/// more): the app layer deletes the persisted row. An [OwnOhSetUpdate] cannot
/// say this when it was the channel's last mailbox.
class OwnOhRemovedUpdate extends StateUpdate {
  final List<int> ohId;
  final String? channelId;

  const OwnOhRemovedUpdate({required this.ohId, required this.channelId});

  @override
  String? get batchChannelId => channelId;
}
