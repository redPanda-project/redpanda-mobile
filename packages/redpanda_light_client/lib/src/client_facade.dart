import 'package:redpanda_light_client/src/domain/sign.dart';
import 'package:redpanda_light_client/src/domain/picture_reference.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:redpanda_light_client/src/domain/decrypted_message.dart';
import 'package:redpanda_light_client/src/domain/garlic_session_update.dart';

import 'dart:typed_data';

import 'package:redpanda_light_client/src/domain/channel_doctor_report.dart';
import 'package:redpanda_light_client/src/domain/crypto_state_update.dart';
import 'package:redpanda_light_client/src/crypto/group_intents.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/loopback_result.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/garlic/node_scorer.dart';
import 'package:redpanda_light_client/src/models/connection_status.dart';
import 'package:redpanda_light_client/src/models/peer_stats_snapshot.dart';

/// The primary interface for the App to interact with the RedPanda Network.
abstract class RedPandaClient {
  /// Stream of connection status updates.
  Stream<ConnectionStatus> get connectionStatus;

  /// Stream of connected peer count.
  Stream<int> get peerCountStream;

  /// Connects to the network (starts background services).
  Future<void> connect();

  /// Disconnects from the network.
  Future<void> disconnect();

  /// App went to background: persist peer state and slow the connection
  /// maintenance down. Part of the facade (T26) so the app's lifecycle
  /// listener reaches the production isolate client too — a type check on
  /// the concrete class silently dropped these signals before.
  void onPause();

  /// App returned to foreground: resume fast connection maintenance AND
  /// catch up immediately (T26, iOS foreground-only reception) — an instant
  /// reconnect check plus an immediate mailbox poll instead of waiting for
  /// the next 5–30 s tick. Target: messages visible ≤10 s after opening.
  void onResume();

  /// Sends [body] to the 1:1 channel or the registered group
  /// [conversationId], encrypted with its keys.
  ///
  /// [messageId] is the stable 16-byte network message id as a hex string. It
  /// is carried inside the encrypted payload (ChannelMessage.message_id) and is
  /// what the receiver deduplicates on. Callers MUST pass the same [messageId]
  /// on every retry of the same logical message so re-sends are deduplicated.
  /// If omitted, a fresh random id is generated.
  ///
  /// [sentAtMs] is the time the message names; pass the same one on every
  /// try. Defaults to now.
  ///
  /// A group message is encrypted once with the own sender chain (envelope v5)
  /// and fanned out to every other member's group OH (master spec MS08,
  /// Decisions 1/5/7), with [onlyMemberIds] only to those of them; a 1:1
  /// channel ignores it. Throws [GroupSendException] when one or more members
  /// could not be reached. A retry re-encrypts with the next chain key;
  /// members that already received the message drop the duplicate by message
  /// id.
  ///
  /// Throws [GroupNotRegisteredException] when neither a group nor channel
  /// keys are registered for [conversationId].
  ///
  /// Returns the message id (hex) that was actually used.
  Future<String> sendMessage(
    String conversationId,
    MessageBody body, {
    String? messageId,
    int? sentAtMs,
    Set<String>? onlyMemberIds,
  });

  /// The name this user goes by, or null. From then on it goes along with
  /// every 1:1 chat message and with the scanner's pairing number, once the
  /// ratchet of the chat no longer rests on the QR code; a message with no
  /// room for it goes without. A received one is a [ContactNameUpdate].
  void setOwnName(String? name);

  /// Adds a peer address (host:port) to the connection pool.
  Future<void> addPeer(String address);

  /// Runs a loopback self-test for [channelId] (T20): deposits a test
  /// message into the channel's OWN mailbox over the regular garlic send path
  /// and waits until the regular fetch pipeline receives and decrypts it. The
  /// test message never surfaces as a chat message.
  ///
  /// Never throws — failures (no own mailbox, not connected, timeout) are
  /// reported in [LoopbackResult.error].
  Future<LoopbackResult> runLoopbackTest(String channelId);

  /// Runs the connection doctor for [channelId] (T25): a sequence of
  /// diagnostic stages — host node reachable (TCP + handshake), own OH
  /// announced/renewed, counterpart OH known, last successful fetch age, and the
  /// loopback self-test (T20, reused) — each reported with a traffic-light
  /// [DoctorStatus], its runtime and a human-readable detail instead of a
  /// silent fail. Reuses only existing client state and the existing loopback
  /// path; introduces no new wire commands.
  ///
  /// Never throws — a broken stage is reported inside the returned report.
  Future<ChannelDoctorReport> runChannelDoctor(String channelId);

  /// Stream of periodic peer stats snapshots from the network layer.
  Stream<PeerStatsSnapshot> get peerStatsStream;

  /// Registers an Outbound Handle on a connected Full Node.
  /// Returns an [OHRegistration] on success.
  Future<OHRegistration> registerOutboundHandle({String? channelId});

  /// Fetches messages from the given OH mailbox.
  Future<List<DecryptedMessage>> fetchMessages(OHRegistration oh);

  /// Re-activates a previously registered (persisted) Outbound Handle so it
  /// is polled again and auto-renewed. Does not contact the network.
  Future<void> restoreOutboundHandle(OHRegistration registration);

  /// Gives up a mailbox registered here which nothing is to use: it is no
  /// longer polled or renewed. Does not contact the network.
  Future<void> releaseOutboundHandle(OHRegistration registration);

  /// Brackets the restore of persisted channels and mailboxes: in between,
  /// no mailbox is added or moved, because the own set is still incomplete.
  /// Call [beginStateRestore] before the first restoring call and
  /// [completeStateRestore] after the last one.
  void beginStateRestore();
  void completeStateRestore();

  /// Says what became of the [ReceivedBatch] [batchId]: stored, but for the
  /// messages in [notStored], or with [stored] false not at all. Only then
  /// does the client confirm it and fetch on.
  void confirmReceived(
    String batchId, {
    bool stored = true,
    Set<String> notStored = const {},
  });

  /// **The** state channel: every one-way state change the network layer
  /// publishes — ratchet and garlic session state (MS03b/MS05), OH mailbox
  /// cursor/expiry and fetch outcomes, own-OH and counterpart-OH sets (T21/T42),
  /// routing- and channel-ACKs (MS06), node scores and group state (MS08).
  ///
  /// Consumers take the typed projection they care about:
  /// `client.stateUpdates.of<RatchetStateUpdate>()`. New state events cost no
  /// plumbing here — see [StateUpdate] for what belongs on this channel and
  /// what does not.
  Stream<StateUpdate> get stateUpdates;

  /// Ensures this channel has the target redundancy of own mailboxes (T42:
  /// k=3 on disjoint Full Nodes). Registers additional OHs when fewer than the
  /// target exist and a disjoint node is reachable, publishes the enlarged set
  /// as an [OwnOhSetUpdate] and announces it to the partner in-band.
  /// A graceful no-op when only one node is reachable. Never throws.
  Future<void> ensureOhRedundancy(String channelId);

  /// Registers channel encryption keys so [sendMessage] can encrypt outgoing
  /// messages for [channelId]. Optionally associates a counterpart OH ID for routing.
  ///
  /// [counterpartOhEndpoint] is the host:port of the node hosting the counterpart's OH
  /// (from the OHDescriptor). MS04 uses it to keep the destination node out
  /// of the garlic hop path.
  ///
  /// MS03b: the channel ratchet is initialized from these keys.
  /// [isChannelCreator] must reflect the true role — `true` only on the
  /// device that generated the channel (it holds the channel auth private
  /// key), `false` on a device that joined via QR code; with mismatched
  /// roles the two ratchets cannot line up. [ratchetState] restores a
  /// previously persisted ratchet (published as [RatchetStateUpdate]); it is ignored
  /// when the client already holds a live session for [channelId], because
  /// the in-memory state is always the most advanced.
  ///
  /// MS05: [sessionTags] (tag hex → createdAtMs) and [pendingRgbHex] restore
  /// the persisted reverse-garlic session state (published as [GarlicSessionUpdate]);
  /// like [ratchetState], they are applied only on the first registration of
  /// [channelId] — live state always wins.
  void addChannelKeys(
    String channelId,
    List<int> encryptionKey, {
    List<int>? channelSecret,
    String? ownDisplayName,
    List<int>? counterpartOhId,
    String? counterpartOhEndpoint,
    List<OHDescriptor>? counterpartOhSet,
    required bool isChannelCreator,
    String? ratchetState,
    Map<String, int>? sessionTags,
    String? pendingRgbHex,
  });

  /// Restores persisted node scores on startup. Live in-memory scores win.
  void restoreNodeScores(List<NodeScore> scores);

  // -----------------------------------------------------------------------
  // Crypto state of protocol 24
  // -----------------------------------------------------------------------

  /// Whether the client keeps a signed crypto policy and identity bundles,
  /// which the app stores for it. Only with protocol 24 switched on and a
  /// root to trust; otherwise the app neither reads nor writes them.
  bool get keepsCryptoState;

  /// Hands over what the app has stored. No policy is in effect before.
  Future<void> restoreCryptoState(StoredCryptoState state);

  /// Answers a [PolicyStoreRequest]: whether [signedPolicy] is now durably
  /// stored.
  void confirmPolicyPersisted(Uint8List signedPolicy, {required bool stored});

  // -----------------------------------------------------------------------
  // Groups (Frontend MS08)
  // -----------------------------------------------------------------------

  /// Registers a group (the group counterpart of [addChannelKeys]) so
  /// [sendMessage] can encrypt for it and fetched items from the group
  /// OH (registered under `channelId = groupId`) can be decrypted.
  /// Persisted state travels in [GroupRegistration.cryptoStateJson],
  /// `pendingItems` and `pendingRotations`; like the channel state it is
  /// applied only on the first registration — live state wins.
  void registerGroup(GroupRegistration registration);

  /// Forgets the group and gives up its own mailboxes: they are no longer
  /// fetched, renewed or replaced, and nothing more is processed or sent for
  /// the group. A later [registerGroup] of the same id starts afresh. Mailboxes
  /// are given up also if the group was never registered; those of a 1:1
  /// channel with the same id are kept.
  void unregisterGroup(String groupId);

  /// Forgets the 1:1 channel [channelId] with its keys, its session state and
  /// its own mailboxes: nothing of it is fetched, renewed, published, looked
  /// up or reported any more. Completes once the state is gone; no
  /// [stateUpdates] of it follow. A later [addChannelKeys] of the same id
  /// starts afresh. The mailboxes of a group with the same id are kept.
  Future<void> removeChannel(String channelId);

  /// Sends [sign] to one mailbox of the contact and returns its message id
  /// (hex). No routing ACK is asked for and no reply path travels. With
  /// [otherMailbox] another known mailbox than the usual one is taken, if
  /// there is one. Fails with [SignSendException]; nothing is encrypted more
  /// than 5 s after the call, or after [deadline].
  Future<String> sendSign(
    String conversationId,
    Sign sign, {
    required bool otherMailbox,
    DateTime? deadline,
  });

  /// Deposits the sealed picture piece [bytes] in one mailbox of the contact,
  /// the one at [turn] modulo their number. No ACK, no reply path, no ratchet
  /// step, and no wait for an open batch. A [TimeoutException] or
  /// [WorkerRestartedError] of an app's client means that it may have been
  /// sent; sending it again does no harm. Throws [UnknownCounterpartException]
  /// without a mailbox, [GroupNotRegisteredException] without the chat, and
  /// [DepositException]: [DepositStatus.badRequest] if [bytes] are no piece,
  /// too long for the way, or for a group, which no retry changes,
  /// [DepositStatus.noRoute] or [DepositStatus.lost] else.
  Future<void> sendPicturePiece(
    String conversationId,
    Uint8List bytes, {
    required int turn,
  });

  /// Sends [report] to the contact, encrypted, to the known mailbox at [turn]
  /// modulo their number; the caller counts the turns. Fails with [PictureReportSendException]; like [sendSign] it
  /// waits until what was received is stored and is not encrypted more than
  /// 5 s after the call, or after [deadline]. The caller counts it as a
  /// re-send if it was encrypted, and also after a [TimeoutException] or
  /// [WorkerRestartedError], which leave that open.
  Future<void> sendPictureReport(
    String conversationId,
    PictureReport report, {
    required int turn,
    DateTime? deadline,
  });

  /// Admin only (Decision 9): installs a new key epoch for [members] (the
  /// full replacement list), seals one rotation box per other member and
  /// delivers them (Decisions 3/6/12). Boxes that could not be delivered
  /// stay pending (see [GroupStateUpdate.pendingRotations]) and are retried
  /// via [retryPendingRotations].
  ///
  /// Throws [GroupTooLargeException] when the member list does not fit one
  /// packet; nothing has changed then.
  Future<void> rotateGroupKey(
    String groupId, {
    required List<GroupMemberInfo> members,
    String? label,
  });

  /// Like [rotateGroupKey], but the boxes are only sealed, installed and
  /// emitted, not sent: [retryPendingRotations] sends them once the app has
  /// stored the new state.
  Future<void> rotateGroupKeyDeferred(
    String groupId, {
    required List<GroupMemberInfo> members,
    String? label,
  });

  /// Re-sends sealed rotation boxes that could not be delivered yet. A box
  /// too large for one packet makes this rotate anew; in a group too large
  /// for that such boxes stay pending and nothing else happens (see
  /// `isOversizeRotationBox`).
  ///
  /// With [storedEpoch], the epoch the app has stored for the group, nothing
  /// is sent (and nothing is rotated) unless it equals the current epoch of
  /// the group. If it is lower, the state is emitted again, in case the app
  /// lost the update. A rotation made here is not sent either; the next call
  /// does that.
  ///
  /// [storedRevision] is the revision inside the stored crypto state; it says
  /// more exactly which boxes may go out, and [storedEpoch] counts without it.
  Future<void> retryPendingRotations(
    String groupId, {
    int? storedEpoch,
    int? storedRevision,
  });

  /// Asks for a change of a group, admins only. It is stored first and made
  /// at once, or later if the own group mailbox cannot be fetched; the boxes
  /// go out with [retryPendingRotations] once the state is stored.
  Future<GroupChangeResult> changeGroup(String groupId, GroupIntent intent);

  /// Sends one message of the comparison of words (`PairingState.outgoing`;
  /// exactly one of [commit] and [nonce]) to all mailboxes of the contact of
  /// [channelId], once. Throws [PairingSendException] when it did not go out.
  Future<void> sendPairing(
    String channelId, {
    List<int>? commit,
    List<int>? nonce,
  });

  /// Sends a group handshake (invite proposal / join accept, Decision 8)
  /// over the existing 1:1 channel [channelId], ratchet-encrypted like any
  /// other 1:1 message. [handshake] is a serialized `GroupHandshake`.
  Future<void> sendGroupHandshake(String channelId, List<int> handshake);

  /// Admin only: broadcasts a rename to the group (GroupControl over v5).
  Future<void> sendGroupInfoUpdate(String groupId, String label);
}

extension RedPandaClientMessages on RedPandaClient {
  /// The messages among [RedPandaClient.stateUpdates].
  Stream<DecryptedMessage> get incomingMessages =>
      stateUpdates.of<DecryptedMessage>();
}
