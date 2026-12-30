import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/client/isolate_protocol.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/crypto_state_update.dart';
import 'package:redpanda_light_client/src/domain/garlic_session_update.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/oh_mailbox_update.dart';
import 'package:redpanda_light_client/src/domain/received_batch.dart';
import 'package:redpanda_light_client/src/domain/rendezvous_state_update.dart';
import 'package:redpanda_light_client/src/domain/counterpart_oh_update.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/garlic/node_scorer.dart';

/// The state a respawned network worker has to be re-initialized with:
/// known peers, channel keys (with the LATEST ratchet/garlic/counterpart-OH
/// state),
/// own OH registrations, groups and node scores.
///
/// This is a **projection of the state channel**, not a second source of
/// truth: [apply] folds every [StateUpdate] that changes worker-restorable
/// state into the cached commands, so a respawn never replays stale crypto
/// state (which would break the ratchet chain or resurrect a dead mailbox).
/// Extracted from `RedPandaIsolateClient` so it is unit-testable without an
/// isolate — and so the isolate client itself holds no per-event logic.
///
/// A new [StateUpdate] type only needs a branch here when it changes what a
/// restarted worker must be told; everything else flows through untouched.
class WorkerReplayState {
  final Set<String> _peers = {};
  final Map<String, CmdAddChannelKeys> _channels = {};
  final Map<String, CmdRestoreOutboundHandle> _handles = {};
  final Map<String, CmdRegisterGroup> _groups = {};

  /// Groups that were left and channels that were removed; a late update must
  /// not bring them back.
  final Set<String> _forgotten = {};

  /// T44 rendezvous merge state per channel id (TD117), fed from
  /// [RendezvousStateUpdate] — serialized exactly as the worker exported it.
  final Map<String, String> _rendezvousMergeState = {};
  List<NodeScore>? _nodeScores;
  String? _ownName;

  /// The crypto state as the app holds it: what it handed over, the policy
  /// writes it confirmed since and the bundle changes. Bundles least recently
  /// changed first.
  bool _cryptoRestored = false;
  Uint8List? _signedPolicy;
  bool _policyUnreadable = false;
  final Map<String, StoredBundle> _bundles = {};

  /// A later call adds to what is known, as the client does: the app repeats
  /// it after reading failed.
  void recordCryptoState(StoredCryptoState state) {
    if (!state.policyUnreadable) {
      _signedPolicy = state.signedPolicy;
      _policyUnreadable = false;
    } else if (!_cryptoRestored) {
      _policyUnreadable = true;
    }
    _cryptoRestored = true;
    final known = Map.of(_bundles);
    _bundles.clear();
    for (final bundle in state.bundles) {
      _bundles[HEX.encode(bundle.fingerprint)] = bundle;
    }
    for (final MapEntry(:key, :value) in known.entries) {
      final handed = _bundles[key];
      if (handed == null || value.seq >= handed.seq) {
        _bundles.remove(key);
        _bundles[key] = value;
      }
    }
  }

  /// A policy the app confirmed to have written.
  void recordStoredPolicy(Uint8List signedPolicy) {
    _signedPolicy = signedPolicy;
    _policyUnreadable = false;
  }

  void recordPeer(String address) => _peers.add(address);

  /// Records the channel registration a respawned worker has to replay.
  ///
  /// T111: a re-registration may carry only a SUBSET of a channel's state
  /// (a caller that holds the channel row but not the live garlic session).
  /// Recording it as a wholesale replace dropped the session tags, the
  /// pending RGB and the display name from the projection, so the respawned
  /// worker came back with crypto state OLDER than the app had already
  /// persisted — the H8 bug class, one level up.
  ///
  /// The projection therefore applies the same precedence the worker itself
  /// applies (`RedPandaLightClient.addChannelKeys`): what is already known
  /// wins, and a re-registration may only fill gaps.
  void recordChannelKeys(CmdAddChannelKeys cmd) {
    _forgotten.remove(cmd.channelId);
    final old = _channels[cmd.channelId];
    if (old == null) {
      _channels[cmd.channelId] = cmd;
      return;
    }
    // The counterpart mailbox and the garlic session are patched from live state
    // (`CounterpartOhUpdate` / `GarlicSessionUpdate`), so once either is known at
    // all it must survive a partial re-register untouched — including a
    // pending RGB that a live update legitimately set back to null.
    final knowsCounterpartOh =
        old.counterpartOhSet != null || old.counterpartOhId != null;
    final knowsGarlic = old.sessionTags != null || old.pendingRgbHex != null;
    _channels[cmd.channelId] = CmdAddChannelKeys(
      old.channelId,
      old.encryptionKey,
      channelSecret: old.channelSecret ?? cmd.channelSecret,
      // The display name is the ONE field a re-registration legitimately
      // CHANGES (the user renamed themselves): null means "unchanged" here
      // exactly as in `RendezvousManager.register`, a non-null name is the
      // newest one and wins. Keeping the old name would replay a name the
      // app has already replaced — and since a re-register sent while no
      // worker is attached is dropped in favour of this projection, the
      // rename would be lost until the next one.
      ownDisplayName: cmd.ownDisplayName ?? old.ownDisplayName,
      counterpartOhId: knowsCounterpartOh
          ? old.counterpartOhId
          : cmd.counterpartOhId,
      counterpartOhEndpoint: knowsCounterpartOh
          ? old.counterpartOhEndpoint
          : cmd.counterpartOhEndpoint,
      counterpartOhSet: knowsCounterpartOh
          ? old.counterpartOhSet
          : cmd.counterpartOhSet,
      isChannelCreator: old.isChannelCreator,
      ratchetState: old.ratchetState ?? cmd.ratchetState,
      sessionTags: knowsGarlic ? old.sessionTags : cmd.sessionTags,
      pendingRgbHex: knowsGarlic ? old.pendingRgbHex : cmd.pendingRgbHex,
    );
  }

  bool hasGroup(String groupId) => _groups.containsKey(groupId);

  /// Whether [forgetGroup] or [forgetChannel] was called and the id not
  /// recorded again.
  bool isForgotten(String? channelId) => _forgotten.contains(channelId);

  /// Drops a 1:1 channel, as `removeChannel` does in the worker. The mailboxes
  /// of a group with the same id are left alone.
  void forgetChannel(String channelId) {
    _channels.remove(channelId);
    _rendezvousMergeState.remove(channelId);
    if (_groups.containsKey(channelId)) return;
    _forgotten.add(channelId);
    _handles.removeWhere((_, cmd) => cmd.channelId == channelId);
  }

  void recordOutboundHandle(CmdRestoreOutboundHandle cmd) =>
      _handles[HEX.encode(cmd.ohId)] = cmd;

  void forgetOutboundHandle(List<int> ohId) =>
      _handles.remove(HEX.encode(ohId));

  /// Follows the precedence of `RedPandaLightClient.registerGroup`: a known
  /// group is only replaced while it has no key and the identity differs.
  void recordGroup(CmdRegisterGroup cmd) {
    _forgotten.remove(cmd.registration.groupId);
    final old = _groups[cmd.registration.groupId]?.registration;
    if (old != null &&
        (old.keyEpoch > 0 ||
            old.myMemberIdHex == cmd.registration.myMemberIdHex)) {
      return;
    }
    _groups[cmd.registration.groupId] = cmd;
  }

  /// Drops a group and its mailboxes, as `unregisterGroup` does in the worker.
  /// Returns false if the id is the one of a 1:1 channel, whose mailboxes are
  /// left alone.
  bool forgetGroup(String groupId) {
    _groups.remove(groupId);
    if (_channels.containsKey(groupId)) return false;
    _forgotten.add(groupId);
    _handles.removeWhere((_, cmd) => cmd.channelId == groupId);
    return true;
  }

  void recordNodeScores(List<NodeScore> scores) => _nodeScores = scores;

  void recordOwnName(String? name) => _ownName = name;

  /// Folds one state update into the cached restore commands.
  void apply(StateUpdate update) {
    switch (update) {
      case ReceivedBatch(:final updates):
        updates.forEach(apply);
      case BundleCacheUpdate(:final upserts, :final removed):
        for (final fingerprint in removed) {
          _bundles.remove(HEX.encode(fingerprint));
        }
        for (final bundle in upserts) {
          final key = HEX.encode(bundle.fingerprint);
          _bundles.remove(key);
          _bundles[key] = bundle;
        }
      case RatchetStateUpdate(:final channelId, :final stateJson):
        _patchChannel(channelId, ratchetState: stateJson);
      case GarlicSessionUpdate(
        :final channelId,
        :final sessionTags,
        :final pendingRgbHex,
      ):
        // A garlic update is an authoritative snapshot: pendingRgbHex may
        // legitimately become null (block consumed).
        _patchChannel(
          channelId,
          sessionTags: sessionTags,
          pendingRgbHex: pendingRgbHex,
          patchGarlic: true,
        );
      case CounterpartOhUpdate(:final channelId, :final descriptors):
        // T42: the partner announced a new mailbox set — keep the cached
        // primary in sync so a respawned worker sends to the current mailbox.
        if (descriptors.isEmpty) return;
        final primary = descriptors.first;
        _patchChannel(
          channelId,
          counterpartOhId: primary.handleId,
          counterpartOhEndpoint: primary.serverEndpoint,
          counterpartOhSet: [
            for (final d in descriptors)
              OhDescriptorData(
                endpoint: d.serverEndpoint,
                ohId: d.handleId,
                authPublicKey: d.authPublicKey,
              ),
          ],
          patchCounterpartOh: true,
        );
      case OhMailboxUpdate(:final ohId, :final lastCursor, :final expiresAtMs):
        final key = HEX.encode(ohId);
        final old = _handles[key];
        if (old == null) return;
        _handles[key] = CmdRestoreOutboundHandle(
          ohId: old.ohId,
          privateKeyBytes: old.privateKeyBytes,
          expiresAtMs: expiresAtMs,
          channelId: old.channelId,
          serverEndpoint: old.serverEndpoint,
          lastCursor: lastCursor,
        );
      case OwnOhSetUpdate(:final channelId, :final handles):
        // T21 failover / T42 multi-OH: the worker changed a channel's own-OH
        // SET. Rebuild this channel's entries from exactly that set — a
        // respawned worker must restore the current handles, not dead ones.
        // An empty set therefore CLEARS the channel's entries: the cache
        // mirrors the worker's live set, it is not a "last known good" store.
        // (No producer emits an empty set today — `_emitOwnOhSet` only fires
        // after a successful registration — but the mirror rule is what makes
        // the cache safe.)
        if (_forgotten.contains(channelId)) return;
        if (channelId != null) {
          _handles.removeWhere((_, cmd) => cmd.channelId == channelId);
        }
        for (final h in handles) {
          _handles[HEX.encode(h.ohId)] = CmdRestoreOutboundHandle(
            ohId: h.ohId,
            privateKeyBytes: h.keypair.privateKeyBytes.toList(),
            expiresAtMs: h.expiresAtMs,
            channelId: channelId,
            serverEndpoint: h.serverEndpoint,
            lastCursor: h.lastCursor,
          );
        }
      case OwnOhRemovedUpdate(:final ohId):
        _handles.remove(HEX.encode(ohId));
      case RendezvousStateUpdate(:final channelId, :final mergeStateJson):
        // TD117: the newest snapshot wins wholesale — the worker merges
        // newest-wins per participant before publishing it, so the last one
        // seen is by construction the most complete.
        if (_forgotten.contains(channelId)) return;
        _rendezvousMergeState[channelId] = mergeStateJson;
      case NodeScoreUpdate(:final scores):
        _nodeScores = scores;
      case GroupStateUpdate():
        // Epoch, chains and member list (with the members' current
        // mailboxes, T234) move on while the worker runs.
        final old = _groups[update.groupId]?.registration;
        if (old == null) return;
        // Of the membership which a new join replaced.
        if (update.myMemberIdHex.isNotEmpty &&
            update.myMemberIdHex != old.myMemberIdHex) {
          return;
        }
        _groups[update.groupId] = CmdRegisterGroup(
          GroupRegistration(
            groupId: old.groupId,
            label: update.label,
            // The client counts every state it emits.
            isAdmin: update.revision > 0 ? update.isAdmin : old.isAdmin,
            myMemberIdHex: old.myMemberIdHex,
            mySignSeed: old.mySignSeed,
            myX25519Priv: old.myX25519Priv,
            keyEpoch: update.keyEpoch,
            members: update.members,
            cryptoStateJson: update.cryptoStateJson,
            pendingItems: update.pendingItems,
            pendingRotations: update.pendingRotations,
          ),
        );
      default:
        // Purely informational updates (fetch status, ACKs, handshakes) do
        // not change what a restarted worker needs.
        break;
    }
  }

  /// The commands that re-establish the worker state, in the order they must
  /// be sent (peers → channels → rendezvous → groups → handles → node
  /// scores). A mailbox is fetched as soon as it is there, so the channel keys
  /// and groups which read its items come first. The rendezvous state follows the channels because the worker
  /// registers a channel's rendezvous state in `addChannelKeys`; an entry for
  /// a channel that was never registered is silently ignored there.
  List<IsolateCommand> replayCommands() {
    final scores = _nodeScores;
    return [
      if (_cryptoRestored)
        CmdRestoreCryptoState(
          StoredCryptoState(
            signedPolicy: _signedPolicy,
            policyUnreadable: _policyUnreadable,
            bundles: List.of(_bundles.values),
          ),
        ),
      // before the channels: nothing is sent without it
      if (_ownName != null) CmdSetOwnName(_ownName),
      for (final address in _peers) CmdAddPeer(address),
      ..._channels.values,
      for (final entry in _rendezvousMergeState.entries)
        CmdRestoreRendezvousState(entry.key, entry.value),
      ..._groups.values,
      ..._handles.values,
      if (scores != null && scores.isNotEmpty) CmdRestoreNodeScores(scores),
    ];
  }

  /// Updates the cached [CmdAddChannelKeys] for [channelId] with newer
  /// ratchet, garlic or counterpart-OH state. A channel that was never
  /// registered is not resurrected here — the state belongs to a channel the
  /// worker only learned about from live traffic.
  void _patchChannel(
    String channelId, {
    String? ratchetState,
    Map<String, int>? sessionTags,
    String? pendingRgbHex,
    bool patchGarlic = false,
    List<int>? counterpartOhId,
    String? counterpartOhEndpoint,
    List<OhDescriptorData>? counterpartOhSet,
    bool patchCounterpartOh = false,
  }) {
    final old = _channels[channelId];
    if (old == null) return;
    _channels[channelId] = CmdAddChannelKeys(
      old.channelId,
      old.encryptionKey,
      channelSecret: old.channelSecret,
      ownDisplayName: old.ownDisplayName,
      counterpartOhId: patchCounterpartOh
          ? counterpartOhId
          : old.counterpartOhId,
      counterpartOhEndpoint: patchCounterpartOh
          ? counterpartOhEndpoint
          : old.counterpartOhEndpoint,
      counterpartOhSet: patchCounterpartOh
          ? counterpartOhSet
          : old.counterpartOhSet,
      isChannelCreator: old.isChannelCreator,
      ratchetState: ratchetState ?? old.ratchetState,
      sessionTags: patchGarlic ? sessionTags : old.sessionTags,
      pendingRgbHex: patchGarlic ? pendingRgbHex : old.pendingRgbHex,
    );
  }
}
