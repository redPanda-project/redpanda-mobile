import 'package:equatable/equatable.dart';
import 'package:redpanda_light_client/src/crypto/group_lines.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';

/// One member of a group (Frontend MS08).
///
/// The member id **is** the member's group-specific Ed25519 verify key
/// (master spec MS08, Decision 4) — sender authenticity checks need no
/// separate key lookup, and ids are unlinkable across groups. All fields are
/// isolate-sendable primitives.
class GroupMemberInfo extends Equatable {
  /// 32-byte Ed25519 verify key, lowercase hex (64 chars).
  final String memberIdHex;

  final String displayName;

  /// 20-byte OH mailbox id of the member's group OH; null until the member
  /// has announced it (a member without one cannot receive group messages).
  final List<int>? ohId;

  /// host:port of the node hosting the member's group OH.
  final String? ohEndpoint;

  /// 32-byte X25519 public key for sealed controls (hex, 64 chars).
  final String x25519PubHex;

  /// [roleAdmin] = first admin (the group creator), [roleMember], or
  /// [roleFurtherAdmin]. Both admin values carry equal rights, see [isAdmin].
  final int role;

  const GroupMemberInfo({
    required this.memberIdHex,
    required this.displayName,
    this.ohId,
    this.ohEndpoint,
    required this.x25519PubHex,
    required this.role,
  });

  static const int roleAdmin = 0;
  static const int roleMember = 1;

  /// An admin other than the first one. Deployed apps take the first entry
  /// with role 0 as the only admin, so further admins need their own value.
  static const int roleFurtherAdmin = 2;

  bool get isAdmin => role == roleAdmin || role == roleFurtherAdmin;

  @override
  List<Object?> get props => [
    memberIdHex,
    displayName,
    ohId,
    ohEndpoint,
    x25519PubHex,
    role,
  ];
}

/// Registers a group with the network client (Frontend MS08) — the group
/// counterpart of `addChannelKeys`. Carries only isolate-sendable
/// primitives; persisted state is restored through [cryptoStateJson],
/// [pendingItems] and [pendingRotations] (see [GroupStateUpdate]).
class GroupRegistration {
  /// 32-byte group id, lowercase hex — also the `channelId` of the group OH.
  final String groupId;

  final String label;

  /// True only on the creator device (Decision 9).
  final bool isAdmin;

  /// Own member id (= own Ed25519 verify key, hex).
  final String myMemberIdHex;

  /// Own 32-byte Ed25519 signing seed (group-specific, never leaves the
  /// device except inside this registration to the network isolate).
  final List<int> mySignSeed;

  /// Own 32-byte X25519 private key for unsealing controls.
  final List<int> myX25519Priv;

  /// Current key epoch; 0 while waiting for the first rotation (joiner).
  final int keyEpoch;

  /// Full member list including self.
  final List<GroupMemberInfo> members;

  /// Persisted [GroupCryptoSession] state, or null for a fresh group.
  final String? cryptoStateJson;

  /// Buffered items of a not-yet-installed epoch (Decision 10).
  final List<List<int>> pendingItems;

  /// Sealed rotation boxes not yet delivered, member id hex → payload
  /// (the epoch secret is deleted at install time, so unsent boxes must
  /// survive restarts to retry — Decision 10: rotations arrive reliably).
  final Map<String, List<int>> pendingRotations;

  const GroupRegistration({
    required this.groupId,
    required this.label,
    required this.isAdmin,
    required this.myMemberIdHex,
    required this.mySignSeed,
    required this.myX25519Priv,
    required this.keyEpoch,
    required this.members,
    this.cryptoStateJson,
    this.pendingItems = const [],
    this.pendingRotations = const {},
  });
}

/// A group state change emitted by the network client so the app layer can
/// persist it (Frontend MS08) — the group counterpart of
/// `RatchetStateUpdate`/`GarlicSessionUpdate`. Snapshots the full mutable
/// state: crypto chains, epoch, member list, buffered items and undelivered
/// rotation boxes.
class GroupStateUpdate extends StateUpdate {
  final String groupId;

  /// The own member id of the membership this is about, which a new join
  /// replaces. Empty where it is not said.
  final String myMemberIdHex;

  final String label;
  final int keyEpoch;
  final List<GroupMemberInfo> members;

  /// Serialized [GroupCryptoSession] (key material — on-device only).
  final String cryptoStateJson;

  /// Buffered items of a not-yet-installed epoch (Decision 10).
  final List<List<int>> pendingItems;

  /// Sealed rotation boxes not yet delivered, member id hex → payload.
  final Map<String, List<int>> pendingRotations;

  /// Whether the own entry is an admin's.
  final bool isAdmin;

  /// Removed or left: the group is read, nothing is sent.
  final bool isOut;

  /// The own leave was asked for and is not through.
  final bool leaving;

  /// Changes asked for which wait to be made.
  final bool hasQueued;

  /// What the changes in force did, and the ids of those which lost.
  final List<GroupChangeLine> lines;
  final Set<String> lostIds;

  /// The own leave is through; the group can be deleted.
  final bool leftDone;

  /// Member ids still writing under an older change.
  final Set<String> behind;

  /// Also inside [cryptoStateJson]; see `retryPendingRotations`.
  final int revision;

  const GroupStateUpdate({
    required this.groupId,
    required this.label,
    required this.keyEpoch,
    required this.members,
    required this.cryptoStateJson,
    required this.pendingItems,
    required this.pendingRotations,
    this.myMemberIdHex = '',
    this.isAdmin = false,
    this.isOut = false,
    this.leaving = false,
    this.hasQueued = false,
    this.lines = const [],
    this.lostIds = const {},
    this.leftDone = false,
    this.behind = const {},
    this.revision = 0,
  });

  @override
  String? get batchChannelId => groupId;
}

/// What became of a change asked for with `changeGroup`.
enum GroupChangeResult {
  done,

  /// Stored; made once the own group mailbox has been fetched.
  queued,
  nothingToDo,
  lastAdmin,
  tooLarge,
  notAdmin,
}

/// A group handshake received over an existing 1:1 channel (Decision 8):
/// either an invite proposal (admin → invitee) or a join accept
/// (invitee → admin). Field semantics follow `GroupHandshakeCodec`.
class GroupHandshakeEvent extends StateUpdate {
  /// The 1:1 channel the handshake arrived on.
  final String channelId;

  /// True for an invite proposal, false for a join accept.
  final bool isProposal;

  final String groupIdHex;

  /// Group name (proposal only).
  final String? groupName;

  /// Admin member id to pin (proposal only): key rotations for this group
  /// must carry a signature by this Ed25519 key.
  final String? adminMemberIdHex;

  /// Invitee's member id / X25519 key / group OH (accept only).
  final String? memberIdHex;
  final String? x25519PubHex;
  final List<int>? ohId;
  final String? ohEndpoint;

  const GroupHandshakeEvent({
    required this.channelId,
    required this.isProposal,
    required this.groupIdHex,
    this.groupName,
    this.adminMemberIdHex,
    this.memberIdHex,
    this.x25519PubHex,
    this.ohId,
    this.ohEndpoint,
  });

  @override
  String? get batchChannelId => channelId;
}

/// Upper bound on the size of a group that already exists (master spec
/// MS08, Decision 2). Checked by `registerGroup` (restore at app start)
/// and `rotateGroupKey`, so persisted groups with more than
/// [maxNewGroupMembers] members keep being restored and keep sending and
/// receiving messages. A key rotation of such a group (also the one after
/// removing a member) carries the full member list in one cell: with
/// 10-character names and IPv4 endpoints a list of up to 12 members fits,
/// up to 14 with the endpoints left out (T236), i.e. removals in groups of
/// up to 15. A larger one throws [GroupTooLargeException] and changes
/// nothing. The endpoints are also left out when only the shorter list can
/// ask for a delivery confirmation. New members are admitted only up to [maxNewGroupMembers].
const int maxGroupMembers = 20;

/// Admission limit for new groups and joins (T212), checked by
/// `GroupService.createGroup`, its JoinAccept handling and the create-group
/// screen. A key rotation carries the full member list in one sealed box
/// that is the whole payload of one garlic cell. Up to this many members
/// the box fits the acked budget with the regular return path closed by
/// the own OH host (`GarlicBuilder.maxAckedPayloadLength` with
/// `defaultHopCount` forward and `defaultHopCount + 1` return hops).
///
/// The limit holds under assumptions on the field lengths, as fixed in
/// `group_rotation_size_test.dart`: display names of 16 ASCII characters,
/// a group name of 16 characters, IPv4 OH endpoints of at most 21
/// characters and a two-byte key epoch. Display names (the labels of the
/// 1:1 chats) have no length limit, and the app limits a group name to 128
/// UTF-8 bytes; longer names, or non-ASCII ones, enlarge the box.
const int maxNewGroupMembers = 9;

/// Thrown when a group fan-out could not reach every member (Frontend MS08).
/// The caller retries with the same message id — receivers deduplicate, so
/// members that were already reached simply drop the duplicate.
class GroupSendException implements Exception {
  /// Member ids (hex) whose delivery failed.
  final List<String> failedMemberIds;

  final String message;

  /// The network message id (hex) the partially delivered fan-out used —
  /// callers MUST persist it and retry with the same id, otherwise members
  /// that were already reached would see the retry as a new message.
  /// Null for non-message operations (rotations, renames).
  final String? messageIdHex;

  GroupSendException(this.failedMemberIds, [String? message, this.messageIdHex])
    : message =
          message ??
          'group send failed for ${failedMemberIds.length} member(s)';

  @override
  String toString() => 'GroupSendException: $message';
}
