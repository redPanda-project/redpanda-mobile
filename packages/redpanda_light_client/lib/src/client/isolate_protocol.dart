import 'dart:typed_data';

import 'package:redpanda_light_client/src/domain/channel_doctor_report.dart';
import 'package:redpanda_light_client/src/domain/crypto_state_update.dart';
import 'package:redpanda_light_client/src/diagnostics/rp_diag.dart';
import 'package:redpanda_light_client/src/domain/decrypted_message.dart';
import 'package:redpanda_light_client/src/crypto/group_intents.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/rendezvous_state_update.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/garlic/node_scorer.dart';
import 'package:redpanda_light_client/src/models/connection_status.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/models/peer_stats.dart';

// --- Commands (Main -> Isolate) ---

/// What happens to a command handed to `RedPandaIsolateClient._send` while no
/// worker isolate is attached — during the startup window, and in the gap
/// between a worker's death and its respawn.
///
/// TD115: `_send` used to drop every such command with a debug log, so
/// whether a command survived depended on whether someone had remembered to
/// make it replayable. The choice is now part of the command's type, so a new
/// command cannot silently join the "dropped" class: the field is abstract on
/// [IsolateCommand], the compiler demands a value, and
/// `test/unit/isolate_command_recovery_test.dart` checks that the declared
/// value is TRUE (a command that claims to be re-established must actually be
/// produced by the worker-ready path).
enum CommandRecovery {
  /// The worker-ready path re-sends the CURRENT state for this command type
  /// ([CmdInit], the `WorkerReplayState` projection) or re-derives its effect
  /// from a client flag (`_connectRequested`, `_lifecyclePaused`). A copy sent
  /// while no worker is attached is therefore redundant, not lost, and is
  /// dropped — replaying the newest state beats replaying an old command.
  reestablishedOnWorkerReady,

  /// Nothing re-sends it: the command carries a one-off intent (a send, a
  /// request/response pair, a fire-and-forget top-up). It MUST be buffered
  /// while no worker is attached and flushed once one is ready, otherwise it
  /// is silently lost.
  queuedUntilWorkerReady,
}

sealed class IsolateCommand {
  /// How the isolate client must treat this command while no worker is
  /// attached. Abstract on purpose — see [CommandRecovery].
  CommandRecovery get recovery;

  /// The request id when exactly one caller is waiting for an answer to this
  /// command (the isolate client holds its completer), null when the command
  /// is fire-and-forget.
  ///
  /// Every request/response command already declares `final int requestId`,
  /// which implements this getter — so the distinction needs no second
  /// declaration and cannot drift from the request id actually sent. It
  /// decides what happens to a BUFFERED command when the worker dies: a
  /// request-bound one must go (its completer was just failed, re-running it
  /// would execute a request nobody awaits any more), a fire-and-forget one
  /// must stay (dropping it would be the silent loss of TD115, one respawn
  /// later).
  int? get requestId => null;
}

class CmdInit extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;

  final NodeId? nodeId;
  final KeyPair? keyPair;
  // We might want to pass seeds here too if they are dynamic
  final List<String> seeds;

  /// See `RedPandaLightClient.protocol24` and
  /// `RedPandaLightClient.testRootJson`.
  final bool protocol24;
  final String? testRootJson;
  final String seedPins;

  CmdInit({
    this.nodeId,
    this.keyPair,
    this.seeds = const [],
    this.protocol24 = false,
    this.testRootJson,
    this.seedPins = '',
  });
}

class CmdConnect extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;
}

class CmdDisconnect extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;
}

class CmdAddPeer extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;

  final String address;
  CmdAddPeer(this.address);
}

class CmdLifecyclePause extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;
}

class CmdLifecycleResume extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;
}

/// Switches field diagnostics (T180, [RpDiag]) on or off inside the worker.
/// Re-established from the main isolate's [RpDiag.enabled] on worker ready,
/// so a respawned worker keeps emitting. The worker applies the network gate
/// itself as well ([RpDiag.setEnabled]).
class CmdSetDiagnostics extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;

  final bool enabled;
  CmdSetDiagnostics(this.enabled);
}

class CmdSendMessage extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.queuedUntilWorkerReady;

  @override
  final int requestId;
  final String channelId;
  final String content;

  /// Stable hex message id reused across retries; null to let the network
  /// layer generate a fresh one.
  final String? messageId;
  final int? sentAtMs;
  CmdSendMessage(
    this.requestId,
    this.channelId,
    this.content, {
    this.messageId,
    this.sentAtMs,
  });
}

/// Runs a loopback self-test (T20); answered with [EventLoopbackResult].
class CmdRunLoopbackTest extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.queuedUntilWorkerReady;

  @override
  final int requestId;
  final String channelId;
  CmdRunLoopbackTest(this.requestId, this.channelId);
}

/// Runs the connection doctor (T25); answered with [EventChannelDoctorResult].
class CmdRunChannelDoctor extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.queuedUntilWorkerReady;

  @override
  final int requestId;
  final String channelId;
  CmdRunChannelDoctor(this.requestId, this.channelId);
}

class CmdRegisterOutboundHandle extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.queuedUntilWorkerReady;

  @override
  final int requestId;
  final String? channelId;
  CmdRegisterOutboundHandle(this.requestId, {this.channelId});
}

/// Isolate-sendable form of an [OHDescriptor] (T42 multi-OH): plain
/// primitives that cross the isolate boundary unchanged.
class OhDescriptorData {
  final String endpoint;
  final List<int> ohId;
  final List<int> authPublicKey;
  const OhDescriptorData({
    required this.endpoint,
    required this.ohId,
    required this.authPublicKey,
  });
}

class CmdAddChannelKeys extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;

  final String channelId;
  final List<int> encryptionKey;

  /// T44: the 32-byte channel secret (QR v4), needed for the rendezvous DHT
  /// derivations (record key, signature, k_enc). Null for legacy callers.
  final List<int>? channelSecret;

  /// T44: our display name to advertise in the rendezvous record.
  final String? ownDisplayName;

  final List<int>? counterpartOhId;

  /// MS04: host:port of the node hosting the counterpart's OH; kept out of the
  /// garlic hop path.
  final String? counterpartOhEndpoint;

  /// T42: the full persisted counterpart OH set to restore (multi-OH). Applied only
  /// when no richer set is live yet.
  final List<OhDescriptorData>? counterpartOhSet;

  /// MS03b: true only on the device that generated the channel; decides the
  /// channel ratchet role.
  final bool isChannelCreator;

  /// MS03b: previously persisted ratchet state (JSON) to restore, or null to
  /// initialize a fresh ratchet from the channel key.
  final String? ratchetState;

  /// MS05: persisted outstanding session tags (tag hex → createdAtMs) to
  /// restore; applied only on the first registration of the channel.
  final Map<String, int>? sessionTags;

  /// MS05: persisted pending ReverseGarlicBlock (serialized, hex) to restore.
  final String? pendingRgbHex;

  CmdAddChannelKeys(
    this.channelId,
    this.encryptionKey, {
    this.channelSecret,
    this.ownDisplayName,
    this.counterpartOhId,
    this.counterpartOhEndpoint,
    this.counterpartOhSet,
    required this.isChannelCreator,
    this.ratchetState,
    this.sessionTags,
    this.pendingRgbHex,
  });
}

/// Tops a channel up to the target OH redundancy (T42, k=3). Fire-and-forget:
/// the resulting set is published as an [OwnOhSetUpdate].
class CmdEnsureOhRedundancy extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.queuedUntilWorkerReady;

  final String channelId;
  CmdEnsureOhRedundancy(this.channelId);
}

/// Restores a channel's T44 rendezvous merge state (the newest-known entry
/// per participant, serialized by `RendezvousManager.exportMergeState`) into
/// a respawned worker — TD117.
///
/// Replay-only: no app-layer caller produces it. The projection is fed from
/// the state channel ([RendezvousStateUpdate]) exactly like the mailbox
/// cursor, and `WorkerReplayState.replayCommands` sends it AFTER the channel
/// registrations (the worker needs the channel's rendezvous state to exist
/// before entries can be merged into it).
class CmdRestoreRendezvousState extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;

  final String channelId;

  /// `RendezvousManager.exportMergeState` output (JSON).
  final String mergeStateJson;

  CmdRestoreRendezvousState(this.channelId, this.mergeStateJson);
}

/// The restore of persisted state starts (T234): until
/// [CmdCompleteStateRestore] the worker adds and moves no mailbox.
class CmdBeginStateRestore extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;
}

class CmdCompleteStateRestore extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;
}

/// Re-activates a persisted OH registration inside the isolate so it gets
/// polled and auto-renewed again. Carries only isolate-sendable primitives.
class CmdRestoreOutboundHandle extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;

  final List<int> ohId;
  final List<int> privateKeyBytes;
  final int expiresAtMs;
  final String? channelId;
  final String? serverEndpoint;
  final int lastCursor;
  CmdRestoreOutboundHandle({
    required this.ohId,
    required this.privateKeyBytes,
    required this.expiresAtMs,
    this.channelId,
    this.serverEndpoint,
    this.lastCursor = 0,
  });
}

/// See `RedPandaClient.restoreCryptoState`. A respawned worker gets the
/// confirmed policy and the current bundles.
class CmdRestoreCryptoState extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;

  final StoredCryptoState state;
  CmdRestoreCryptoState(this.state);
}

/// See `RedPandaClient.confirmPolicyPersisted`. A confirmed policy is part of
/// [CmdRestoreCryptoState] for a later worker, and a failed write concerns
/// only the worker that asked.
class CmdPolicyPersisted extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;

  final Uint8List signedPolicy;
  final bool stored;
  CmdPolicyPersisted(this.signedPolicy, {required this.stored});
}

/// Feeds persisted node scores (MS06) back into the isolate on startup.
/// [NodeScore] carries only primitives and is isolate-sendable.
class CmdRestoreNodeScores extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;

  final List<NodeScore> scores;
  CmdRestoreNodeScores(this.scores);
}

/// Registers a group (MS08). [GroupRegistration] carries only
/// isolate-sendable primitives and plain data classes.
class CmdRegisterGroup extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;

  final GroupRegistration registration;
  CmdRegisterGroup(this.registration);
}

/// See `RedPandaClient.releaseOutboundHandle`.
class CmdReleaseOutboundHandle extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;

  final List<int> ohId;
  CmdReleaseOutboundHandle(this.ohId);
}

/// Forgets a group and its own mailboxes (T250).
class CmdUnregisterGroup extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;

  final String groupId;
  CmdUnregisterGroup(this.groupId);
}

/// Forgets a 1:1 channel; answered with [EventChannelRemoved]. Without a
/// worker nothing is sent: the next one is not told about the channel, and a
/// queued copy would remove a channel added again meanwhile.
class CmdRemoveChannel extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.reestablishedOnWorkerReady;

  final int removalId;
  final String channelId;
  CmdRemoveChannel(this.removalId, this.channelId);
}

/// Sends a group message (MS08); answered with [EventMessageSent] /
/// [EventMessageSendFailed] like a 1:1 send.
class CmdSendGroupMessage extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.queuedUntilWorkerReady;

  @override
  final int requestId;
  final String groupId;
  final String content;
  final String? messageId;
  final int? sentAtMs;
  final Set<String>? onlyMemberIds;
  CmdSendGroupMessage(
    this.requestId,
    this.groupId,
    this.content, {
    this.messageId,
    this.sentAtMs,
    this.onlyMemberIds,
  });
}

/// Rotates the group key (MS08, admin only); answered with
/// [EventGroupOpDone].
class CmdRotateGroupKey extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.queuedUntilWorkerReady;

  @override
  final int requestId;
  final String groupId;
  final List<GroupMemberInfo> members;
  final String? label;
  final bool deliver;
  CmdRotateGroupKey(
    this.requestId,
    this.groupId,
    this.members, {
    this.label,
    this.deliver = true,
  });
}

/// Asks for a change of a group; answered with [EventGroupOpDone].
class CmdChangeGroup extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.queuedUntilWorkerReady;

  @override
  final int requestId;
  final String groupId;
  final GroupIntent intent;
  CmdChangeGroup(this.requestId, this.groupId, this.intent);
}

/// Re-sends undelivered sealed rotation boxes (MS08); answered with
/// [EventGroupOpDone].
class CmdRetryPendingRotations extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.queuedUntilWorkerReady;

  @override
  final int requestId;
  final String groupId;
  final int? storedEpoch;
  final int? storedRevision;
  CmdRetryPendingRotations(
    this.requestId,
    this.groupId, {
    this.storedEpoch,
    this.storedRevision,
  });
}

/// Sends a message of the comparison of words; answered with
/// [EventGroupOpDone] like the other operations without a result.
class CmdSendPairing extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.queuedUntilWorkerReady;

  @override
  final int requestId;
  final String channelId;
  final List<int>? commit;
  final List<int>? nonce;
  CmdSendPairing(this.requestId, this.channelId, {this.commit, this.nonce});
}

/// Sends a group handshake over a 1:1 channel (MS08, Decision 8); answered
/// with [EventGroupOpDone].
class CmdSendGroupHandshake extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.queuedUntilWorkerReady;

  @override
  final int requestId;
  final String channelId;
  final List<int> handshake;
  CmdSendGroupHandshake(this.requestId, this.channelId, this.handshake);
}

/// Broadcasts a group rename (MS08, admin only); answered with
/// [EventGroupOpDone].
class CmdSendGroupInfoUpdate extends IsolateCommand {
  @override
  CommandRecovery get recovery => CommandRecovery.queuedUntilWorkerReady;

  @override
  final int requestId;
  final String groupId;
  final String label;
  CmdSendGroupInfoUpdate(this.requestId, this.groupId, this.label);
}

// --- Events (Isolate -> Main) ---
abstract class IsolateEvent {}

class EventConnectionStatus extends IsolateEvent {
  final ConnectionStatus status;
  EventConnectionStatus(this.status);
}

class EventPeerCount extends IsolateEvent {
  final int count;
  EventPeerCount(this.count);
}

class EventLog extends IsolateEvent {
  final String message;
  EventLog(this.message);
}

/// One field-diagnostics event from the worker (T180). Only sent while the
/// worker's [RpDiag] is enabled.
class EventDiag extends IsolateEvent {
  final DiagEvent event;
  EventDiag(this.event);
}

class EventPeerStatsSnapshot extends IsolateEvent {
  final List<PeerStats> allPeers;
  final List<String> activePeerAddresses;
  final List<String> connectingPeerAddresses;
  EventPeerStatsSnapshot(
    this.allPeers,
    this.activePeerAddresses,
    this.connectingPeerAddresses,
  );
}

class EventMessageSent extends IsolateEvent {
  final int requestId;
  final String messageId;
  EventMessageSent(this.requestId, this.messageId);
}

class EventMessageSendFailed extends IsolateEvent {
  final int requestId;
  final String error;

  /// [DepositException.statusName] when the deposit was not made (MS02b),
  /// e.g. 'BAD_REQUEST'. Null for generic failures (no peer, timeout). Travels
  /// as a string so the event stays isolate-sendable; the main side rebuilds
  /// a DepositException from it.
  final String? statusCode;

  /// MS08: member ids (hex) a group fan-out could not reach; the main side
  /// rebuilds a GroupSendException from it. Null for 1:1 sends.
  final List<String>? failedMemberIds;

  /// MS08: the message id (hex) a partially delivered group fan-out used —
  /// travels with the failure so the retry reuses it.
  final String? messageIdHex;

  /// Set when the group was not registered ([GroupNotRegisteredException]).
  final String? unregisteredGroupId;
  EventMessageSendFailed(
    this.requestId,
    this.error, {
    this.unregisteredGroupId,
    this.statusCode,
    this.failedMemberIds,
    this.messageIdHex,
  });
}

/// Outcome of a loopback self-test (T20). Mirrors [LoopbackResult] as
/// isolate-sendable primitives.
class EventLoopbackResult extends IsolateEvent {
  final int requestId;
  final bool success;
  final int? roundtripMs;
  final int? hopCount;
  final String? error;
  EventLoopbackResult({
    required this.requestId,
    required this.success,
    this.roundtripMs,
    this.hopCount,
    this.error,
  });
}

/// Outcome of runChannelDoctor (T25). [ChannelDoctorReport] carries only
/// isolate-sendable primitives (plain data classes + an enum), so it travels
/// as-is like [GroupStateUpdate].
class EventChannelDoctorResult extends IsolateEvent {
  final int requestId;
  final ChannelDoctorReport report;
  EventChannelDoctorResult({required this.requestId, required this.report});
}

class EventIncomingMessage extends IsolateEvent {
  final DecryptedMessage message;
  EventIncomingMessage(this.message);
}

/// Successful OH registration. Carries only isolate-sendable primitives;
/// the keypair travels as its 32-byte private scalar
/// (see OHKeypair.privateKeyBytes / OHKeypair.fromPrivateKeyBytes).
class EventOhRegistered extends IsolateEvent {
  final int requestId;
  final List<int> ohId;
  final List<int> privateKeyBytes;
  final int expiresAtMs;
  final String? channelId;
  final String? serverEndpoint;
  EventOhRegistered({
    required this.requestId,
    required this.ohId,
    required this.privateKeyBytes,
    required this.expiresAtMs,
    this.channelId,
    this.serverEndpoint,
  });
}

class EventOhRegisterFailed extends IsolateEvent {
  final int requestId;
  final String error;

  /// True when the node rejected the registration with RATE_LIMIT (MS02b);
  /// the main side rebuilds a RateLimitException from it.
  final bool rateLimited;

  /// Proto Status name when the node rejected the registration otherwise; the
  /// main side rebuilds a RegistrationRejectedException from it.
  final String? rejectedStatus;
  EventOhRegisterFailed(
    this.requestId,
    this.error, {
    this.rateLimited = false,
    this.rejectedStatus,
  });
}

/// Completion of a group operation (rotate/retry/handshake/rename, MS08).
class EventGroupOpDone extends IsolateEvent {
  final int requestId;

  /// Null on success; otherwise the error description.
  final String? error;

  /// Set when the failure was a partial fan-out ([GroupSendException]).
  final List<String>? failedMemberIds;

  /// [DepositException.statusName] when the deposit was not made.
  final String? statusCode;

  /// Set when a rotation was too large ([GroupTooLargeException]).
  final int? tooLargeMemberCount;

  /// The answer to [CmdChangeGroup].
  final GroupChangeResult? change;

  /// Set when the group was not registered ([GroupNotRegisteredException]).
  final String? unregisteredGroupId;

  /// Set when a [CmdSendPairing] failed ([PairingSendException]): its channel
  /// and whether the message had been encrypted.
  final ({String channelId, bool encrypted})? pairing;

  EventGroupOpDone(
    this.requestId, {
    this.error,
    this.failedMemberIds,
    this.statusCode,
    this.tooLargeMemberCount,
    this.change,
    this.unregisteredGroupId,
    this.pairing,
  });
}

/// The ONE state event (see [StateUpdate]): every one-way state change the
/// worker publishes — ratchet, garlic session, OH mailbox/fetch/own-set/
/// counterpart-set, ACKs, node scores, group state and handshakes — crosses
/// isolate boundary inside this envelope. A new state event needs no new
/// protocol class, no `_handleEvent` branch and no controller here.
///
/// The payload is isolate-sendable by construction: [StateUpdate] subtypes
/// are plain Dart objects (the own-OH set carries [OHRegistration]s whose
/// keypair is just the 32-byte Ed25519 seed plus verify key).
class EventStateUpdate extends IsolateEvent {
  final StateUpdate update;
  EventStateUpdate(this.update);
}

/// The state of the channel of [CmdRemoveChannel] is gone.
class EventChannelRemoved extends IsolateEvent {
  final int removalId;
  EventChannelRemoved(this.removalId);
}
