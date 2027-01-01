import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';

part 'database.g.dart';

class Users extends Table {
  TextColumn get uuid => text()();
  TextColumn get username => text()();
  TextColumn get avatarUrl => text().nullable()();
  TextColumn get publicKey => text().nullable()();

  @override
  Set<Column> get primaryKey => {uuid};
}

// T152: the row class is named `ChannelRow` so it does not collide with the
// light client's domain `Channel` — app files used to import one of the two
// libraries with `hide Channel`. Same pattern as `GroupChannelRow` and
// `NodeScoreRow`.
@DataClassName('ChannelRow')
class Channels extends Table {
  /// The conversation id: `SHA256(channel_pk)` as hex (spec Decision 1).
  ///
  /// T114: this is THE identifier of a 1:1 conversation. It used to be called
  /// `uuid` here, `channelId` in the repositories and `peerUuid` in the chat
  /// screen — four names (with `Messages.conversationId`) for one string. The
  /// app layer says `conversationId` now; the SQL column keeps its historical
  /// name so no migration is needed.
  TextColumn get conversationId => text().named('uuid')();
  TextColumn get label => text()();
  TextColumn get encryptionKey => text()(); // HEX encoded, 32 bytes (k_enc)

  // T44 (QR v4): the 32-byte channel secret shared by the QR. Everything else
  // (k_enc, the channel identity keypair, the rendezvous record keypair) is
  // derived from it. HEX encoded. Nullable only for the migration path; every
  // v4 channel has it.
  TextColumn get channelSecret => text().nullable()(); // HEX encoded, 32 bytes

  // Ed25519 channel identity keypair (T44: derived from channelSecret). The
  // private seed exists only on the device that generated the channel — it is
  // the local role marker (creator vs joiner); a device joining via QR holds
  // only the public key.
  TextColumn get authPrivateKey => text().nullable()(); // HEX encoded
  TextColumn get authPublicKey => text()(); // HEX encoded, 32 bytes

  // OH descriptor of the COUNTERPART's PRIMARY mailbox (for sending messages
  // to them). Mirrors the first entry of counterpartOhSet below.
  //
  // T114: the Dart names say "counterpart" (the human on the other side of
  // this conversation) instead of "peer", which in the light client means a
  // full node. The SQL column names are pinned with `named(...)` to the
  // historical `peer_oh_*` spelling, so this is a pure code-level rename with
  // no migration and no risk to existing databases.
  TextColumn get counterpartOhEndpoint =>
      text().nullable().named('peer_oh_endpoint')();
  TextColumn get counterpartOhId =>
      text().nullable().named('peer_oh_id')(); // HEX encoded
  TextColumn get counterpartOhPublicKey =>
      text().nullable().named('peer_oh_public_key')(); // HEX encoded

  // T42 multi-OH: the counterpart's FULL known mailbox set as a JSON array of
  // OHDescriptor maps ({ep,id,pk}). A send deposits into every entry; the
  // receiver deduplicates by message id. Grown/replaced by the in-band
  // `oh_update` announce. Null until the first announce arrives.
  TextColumn get counterpartOhSet => text().nullable().named('peer_oh_set')();

  // Metadata
  DateTimeColumn get lastSeen => dateTime().nullable()(); // Last message time?

  // MS03b: serialized channel ratchet state (RatchetSession.toJson). Key
  // material — stored in this database, never exported in the QR code; an
  // iPhone backup holds it unless the user turned that off.
  TextColumn get ratchetState => text().nullable()();

  // MS05: latest unused ReverseGarlicBlock received from the channel
  // partner (serialized, hex). Single-use — cleared once a reply used it.
  // Only the newest RGB is kept (each incoming message carries a fresh one).
  TextColumn get pendingRgb => text().nullable()();

  // Made by "My code" and not yet named: reused while nobody has used it.
  BoolColumn get openCode => boolean().withDefault(const Constant(false))();

  // Given by the user, so a name the contact sends does not replace it.
  BoolColumn get nameByHand => boolean().withDefault(const Constant(false))();

  // The comparison of words after pairing (`PairingRecord`). Null: this chat
  // cannot be compared.
  TextColumn get pairing => text().nullable()();

  @override
  Set<Column> get primaryKey => {conversationId};
}

// MS05: outstanding reverse-garlic session tags issued with our RGBs.
// A fetched reply is only accepted when its tag is found here (single-use);
// losing a row silently discards the matching reply, hence persistent.
class SessionTags extends Table {
  TextColumn get tag => text()(); // 16 bytes, hex (32 chars)
  TextColumn get conversationId =>
      text().references(Channels, #conversationId).named('channel_id')();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {tag};
}

// Dedup is scoped per conversation: the sender-chosen message_id is only
// unique within a channel, so the uniqueness constraint spans
// (conversationId, messageId). Rows with a NULL messageId (locally composed
// outgoing messages) are exempt — SQLite treats NULLs as distinct in a unique
// index, so multiple such rows coexist freely.
@TableIndex(
  name: 'idx_messages_conv_message_id',
  columns: {#conversationId, #messageId},
  unique: true,
)
// Within it rows are in id order: what is new since the read mark.
@TableIndex(name: 'idx_messages_conversation_id', columns: {#conversationId})
// The few rows still to be sent, among all chats.
@TableIndex(name: 'idx_messages_status', columns: {#status})
class Messages extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get conversationId =>
      text().references(Channels, #conversationId)();
  // T143 (TD155): there is no `sender_id` any more. It used to carry three
  // meanings (own user uuid / the conversation id standing in for "them" /
  // a group member id) and nothing read it after T114. The author of a row is
  // stated by two facts instead, see [senderMemberId].
  TextColumn get content => text()();
  DateTimeColumn get timestamp => dateTime()();
  IntColumn get status => integer()(); // Enum index
  IntColumn get type => integer()(); // Enum index

  // Network-level message id (hex) for deduplication of fetched messages.
  TextColumn get messageId => text().nullable()();

  // Number of failed send attempts (for retry with exponential backoff).
  IntColumn get retryCount => integer().withDefault(const Constant(0))();

  // Time of the last send attempt; basis for the backoff calculation.
  DateTimeColumn get lastRetryAt => dateTime().nullable()();

  // MS08: authenticated sender member id (hex) for incoming group messages;
  // null for 1:1 messages and own outgoing messages.
  //
  // T143 (TD155): together with [direction] this IS the author identity —
  // one meaning per value, no lookup against the conversation needed:
  //   direction == outgoing                       -> the local user
  //   direction == incoming, senderMemberId null  -> the 1:1 counterpart
  //                                                  (the conversation)
  //   direction == incoming, senderMemberId set   -> that group member
  TextColumn get senderMemberId => text().nullable()();

  // T114: which way the message travelled ([MessageDirection]). Explicit
  // instead of derived from the former sender_id/status — see message_direction.dart.
  // The default is only for the v17 -> v18 upgrade path; both insert paths
  // in MessageRepository set it.
  IntColumn get direction =>
      integer().withDefault(const Constant(MessageDirection.outgoing))();

  // When an incoming message was stored here, by the own clock. Null for own
  // messages and for those stored before schema 27.
  DateTimeColumn get arrivedAt => dateTime().nullable()();

  // What was read, 1:1 only; never goes back. Incoming: 1 read and to report,
  // 2 the report arrived, 3 never to be reported. Outgoing: 1 read by the
  // contact.
  IntColumn get readState => integer().withDefault(const Constant(0))();

  // `messageId` of the message this one answers (32 hex).
  TextColumn get replyTo => text().nullable()();

  // When this device learned that an own message was in a mailbox, delivered
  // and read. Null while unknown and for rows from before schema 32.
  DateTimeColumn get routedAt => dateTime().nullable()();
  DateTimeColumn get deliveredAt => dateTime().nullable()();
  DateTimeColumn get readAt => dateTime().nullable()();
}

// The newest reaction of each person to a message, one taken back included;
// goes where the messages of the chat go.
@DataClassName('ReactionRow')
class Reactions extends Table {
  TextColumn get conversationId => text()();
  TextColumn get targetId => text()(); // `Messages.messageId` it is about
  // 'me', '' for the contact of a 1:1 chat, else the group member id.
  TextColumn get memberId => text()();
  IntColumn get kind => integer()(); // ReactionKind.index
  // Orders the reactions of a person, with [reactionId].
  IntColumn get sentAtMs => integer()();
  TextColumn get reactionId => text()(); // hex
  DateTimeColumn get arrivedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {conversationId, targetId, memberId};
}

// What the signs between this device and a contact leave behind; goes with
// the contact. Times are milliseconds since the epoch.
@DataClassName('ContactSignRow')
class ContactSigns extends Table {
  TextColumn get conversationId => text()();
  // The latest time the contact's app is known to have been on screen.
  IntColumn get lastOnlineAt => integer().nullable()();
  // When the contact last asked, and was last told unasked.
  IntColumn get askedAt => integer().nullable()();
  IntColumn get toldAt => integer().nullable()();
  // When a sign last let waiting messages go.
  IntColumn get releasedAt => integer().nullable()();
  // Signs sent since the contact was last heard from.
  IntColumn get unanswered => integer().withDefault(const Constant(0))();
  // JSON: the newest sign of theirs and the own signs without a proof yet
  // (see SignMemory).
  TextColumn get memory => text().nullable()();

  @override
  Set<Column> get primaryKey => {conversationId};
}

// The picture of a picture message, 1:1 only; [outgoing] tells the two
// directions apart, ids are chosen by the sender. Times are milliseconds since
// the epoch.
@DataClassName('PictureRow')
class Pictures extends Table {
  TextColumn get conversationId => text()();
  TextColumn get id => text()(); // hex
  BoolColumn get outgoing => boolean()();
  // `Messages.messageId` of its message.
  TextColumn get messageId => text()();
  // Null once the picture is finished.
  BlobColumn get key => blob().nullable()();
  IntColumn get size => integer()();
  IntColumn get pieceCount => integer()();
  IntColumn get pieceSize => integer()();
  BlobColumn get sha256 => blob()();
  IntColumn get state => integer()(); // PictureState
  // One bit per piece, lowest first: received, or still to send.
  BlobColumn get pieces => blob()();
  // The last deed and the pauses already waited since it.
  IntColumn get lastAt => integer()();
  IntColumn get step => integer().withDefault(const Constant(0))();
  IntColumn get createdAt => integer()();
  // What the contact still has to hear: PictureTell.
  IntColumn get tell => integer().withDefault(const Constant(0))();
  // Connected time a due question has waited for the own mailboxes.
  IntColumn get waited => integer().withDefault(const Constant(0))();
  // Received: counts the reports about the pictures of the chat. Sent: the
  // rounds asked for.
  IntColumn get turn => integer().withDefault(const Constant(0))();
  // Sent pictures only: pieces deposited, in all and since the chat's last
  // progress; the fewest pieces reported missing; whether one piece may go
  // beyond the bound of the chat; the nudges since the last round.
  IntColumn get sent => integer().withDefault(const Constant(0))();
  IntColumn get stalled => integer().withDefault(const Constant(0))();
  IntColumn get fewest => integer().withDefault(const Constant(0))();
  BoolColumn get single => boolean().withDefault(const Constant(false))();
  IntColumn get nudges => integer().withDefault(const Constant(0))();
  IntColumn get nudgedAt => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {conversationId, id, outgoing};
}

// Received pieces, still sealed. [pieceIndex] is null until it was opened.
@DataClassName('StoredPiece')
@TableIndex(
  name: 'idx_picture_pieces_picture',
  columns: {#conversationId, #pictureId},
)
class StoredPieces extends Table {
  @override
  String get tableName => 'picture_pieces';

  IntColumn get id => integer().autoIncrement()();
  TextColumn get conversationId => text()();
  TextColumn get pictureId => text()(); // hex
  IntColumn get pieceIndex => integer().nullable()();
  BlobColumn get sealed => blob()();
  IntColumn get receivedAt => integer()();
}

// MS08: one row per group this device is a member of. The crypto state
// (sender chains, outer keys, epoch archive) is a JSON snapshot from the
// network isolate (pattern = Channels.ratchetState) and is key material —
// on-device only, never exported.
@DataClassName('GroupChannelRow')
class GroupChannels extends Table {
  // 32-byte group id (hex) — also the conversation id of the own group OH.
  TextColumn get groupId => text()();
  TextColumn get label => text()();
  BoolColumn get isAdmin => boolean().withDefault(const Constant(false))();

  // Own group identity: member id = Ed25519 verify key (hex); the signing
  // seed and X25519 private key never leave the device.
  TextColumn get myMemberId => text()();
  TextColumn get mySignSeed => text()();
  TextColumn get myX25519Priv => text()();

  IntColumn get keyEpoch => integer().withDefault(const Constant(0))();
  TextColumn get cryptoState => text().nullable()();

  // Sealed rotation boxes not yet delivered (JSON: member id hex → payload
  // hex) — the epoch secret is deleted at install, so unsent boxes must
  // survive restarts (MS08, Decision 10).
  TextColumn get pendingRotations => text().nullable()();

  DateTimeColumn get createdAt => dateTime().nullable()();

  // Whether "name a second admin" has been suggested once.
  BoolColumn get secondAdminSuggested =>
      boolean().withDefault(const Constant(false))();

  // Removed or left: the group is read, nothing is sent.
  BoolColumn get isOut => boolean().withDefault(const Constant(false))();

  // Changes asked for which wait to be made.
  BoolColumn get hasQueued => boolean().withDefault(const Constant(false))();

  // Member ids still writing under an older change (JSON list).
  TextColumn get behind => text().nullable()();

  // Who invited this device and over which 1:1 chat; for the shown name.
  TextColumn get inviterId => text().nullable()();
  TextColumn get inviterChannel => text().nullable()();

  @override
  Set<Column> get primaryKey => {groupId};
}

// MS08: the authoritative member list per group (replaced wholesale by each
// key rotation).
@DataClassName('GroupMemberRow')
class GroupMembers extends Table {
  TextColumn get groupId => text().references(GroupChannels, #groupId)();
  // Ed25519 verify key (hex, 64 chars) — the member identity.
  TextColumn get memberId => text()();
  TextColumn get displayName => text()();
  TextColumn get ohId => text().nullable()(); // 20-byte mailbox id, hex
  TextColumn get ohEndpoint => text().nullable()();
  TextColumn get x25519Pub => text()();
  // 0 = first admin, 1 = member, 2 = further admin
  IntColumn get role => integer()();

  @override
  Set<Column> get primaryKey => {groupId, memberId};
}

// MS08: buffered group items of a not-yet-installed key epoch
// (Decision 10) — the fetch acknowledgement already deleted them
// server-side, so they must survive restarts until the rotation arrives.
@DataClassName('GroupPendingItemRow')
class GroupPendingItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get groupId => text().references(GroupChannels, #groupId)();
  BlobColumn get payload => blob()();
  DateTimeColumn get receivedAt => dateTime()();
}

// MS08: pending group invites (proposal received over a 1:1 channel,
// Decision 8) until the user accepts or dismisses them.
@DataClassName('GroupInviteRow')
class GroupInvites extends Table {
  TextColumn get groupId => text()();
  TextColumn get groupName => text()();
  // Pinned admin identity from the proposal: rotations must be signed by it.
  TextColumn get adminMemberId => text()();
  // The 1:1 conversation the proposal arrived on (the reply path for the
  // accept).
  TextColumn get conversationId => text().named('channel_id')();
  DateTimeColumn get receivedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {groupId};
}

// Answers to invites the admin device has not dealt with yet, one row per
// group and newcomer.
@DataClassName('JoinAnswerRow')
class JoinAnswers extends Table {
  TextColumn get groupId => text()();
  TextColumn get memberId => text()();
  // The 1:1 conversation the answer arrived on.
  TextColumn get conversationId => text()();
  // The encoded handshake.
  BlobColumn get handshake => blob()();
  DateTimeColumn get receivedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {groupId, memberId};
}

// T251: group invites the admin has not been able to send yet, one row per
// group and 1:1 conversation, deleted once the invite went out.
@DataClassName('UnsentInviteRow')
class UnsentInvites extends Table {
  TextColumn get groupId => text()();
  TextColumn get conversationId => text()();

  @override
  Set<Column> get primaryKey => {groupId, conversationId};
}

// What this device keeps per chat for itself, contact or group. No row means
// nothing read and no draft.
@DataClassName('ChatStateRow')
class ChatStates extends Table {
  TextColumn get conversationId => text()();

  /// Row id of the newest message that has been read.
  IntColumn get readUpTo => integer().withDefault(const Constant(0))();

  /// Text typed but not sent.
  TextColumn get draft => text().nullable()();

  @override
  Set<Column> get primaryKey => {conversationId};
}

// MS08: per-member delivery receipts for outgoing group messages
// (Decision 13: routed/delivered aggregate over ALL members).
@DataClassName('MessageReceiptRow')
class MessageReceipts extends Table {
  TextColumn get conversationId => text()(); // group id
  TextColumn get messageId => text()(); // network message id (hex)
  TextColumn get memberId => text()();
  BoolColumn get routed => boolean().withDefault(const Constant(false))();
  BoolColumn get delivered => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {conversationId, messageId, memberId};
}

/// The ways of the own 1:1 messages, one row per attempt and way, in the order
/// they were stored. See `MessageWayRepository`.
@DataClassName('MessageWayRow')
class MessageWays extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get conversationId => text()();
  TextColumn get messageId => text()(); // `Messages.messageId`
  TextColumn get attemptId => text()();
  IntColumn get way => integer()(); // number of the copy
  // Milliseconds since the epoch, as all times here.
  IntColumn get handedOverAt => integer()();
  TextColumn get entryId => text().nullable()();
  TextColumn get stationIds => text()(); // comma separated
  TextColumn get mailboxId => text()();
  TextColumn get hostId => text().nullable()();
  BoolColumn get endsAtHost => boolean().nullable()();
  BoolColumn get asksReceipt => boolean()();
  BoolColumn get viaReplyPath => boolean()();
  IntColumn get status => integer().nullable()(); // of the receipt
  IntColumn get serverTimeMs => integer().nullable()(); // by the node
  // When the receipt was read or given up; with no [status]: no receipt.
  IntColumn get answeredAt => integer().nullable()();
  IntColumn get pickedUpAt => integer().nullable()();
  BoolColumn get pickedUpBounded => boolean().nullable()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {conversationId, messageId, attemptId, way},
  ];
}

// What bounds the resends of a chat, per member.
@DataClassName('ChainCounterRow')
class ChainCounters extends Table {
  TextColumn get conversationId => text()();

  /// '' in a 1:1 chat.
  TextColumn get memberId => text()();

  /// Encryptions for waiting messages since the member last confirmed one.
  IntColumn get resends => integer().withDefault(const Constant(0))();

  /// When the member was last heard from, in milliseconds since the epoch.
  IntColumn get heardAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {conversationId, memberId};
}

// MS06: R-ACK-based reliability of known full nodes (garlic hop candidates).
// Written from NodeScore snapshots emitted by the network isolate and fed
// back on startup so scores survive app restarts. The row class is renamed
// to avoid clashing with the light client's NodeScore domain class.
@DataClassName('NodeScoreRow')
class NodeScores extends Table {
  TextColumn get nodeId => text()(); // 20-byte KademliaId, hex (40 chars)
  IntColumn get successCount => integer().withDefault(const Constant(0))();
  IntColumn get failureCount => integer().withDefault(const Constant(0))();
  IntColumn get avgLatencyMs => integer().withDefault(const Constant(0))();
  DateTimeColumn get lastUpdated => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {nodeId};
}

// The newest signed crypto policy (protocol 24): one row. The bytes are
// verified by the network isolate when it gets them; nothing here is trusted.
@DataClassName('StoredPolicyRow')
class StoredPolicies extends Table {
  /// Always 0.
  IntColumn get id => integer()();
  BlobColumn get signedPolicy => blob()();

  @override
  Set<Column> get primaryKey => {id};
}

// What the network isolate knows about other identities (protocol 24): a
// verified key bundle or, without its bytes, a tombstone.
@DataClassName('KeyBundleRow')
class KeyBundles extends Table {
  BlobColumn get fingerprint => blob()();
  IntColumn get seq => integer()();
  BlobColumn get bundleHash => blob()();

  /// Unix seconds.
  IntColumn get keepUntil => integer()();
  BlobColumn get signedBundle => blob().nullable()();

  /// Milliseconds since the epoch of the last change; rows are handed back in
  /// this order.
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {fingerprint};
}

class Peers extends Table {
  TextColumn get address => text()();
  TextColumn get nodeId => text().nullable()();

  /// MS04: 32-byte X25519 encryption public key (hex, 64 chars) from the
  /// peer exchange — required for the peer to qualify as a garlic hop.
  TextColumn get encryptionPublicKey => text().nullable()();
  IntColumn get averageLatencyMs =>
      integer().withDefault(const Constant(9999))();
  IntColumn get successCount => integer().withDefault(const Constant(0))();
  IntColumn get failureCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get lastSeen => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {address};
}

class OutboundHandles extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get ohId =>
      text()(); // HEX encoded, 20-byte KademliaId (40 hex chars)
  BlobColumn get keypairBytes => blob()(); // Serialized ECDSA keypair
  TextColumn get serverEndpoint => text()();
  DateTimeColumn get expiresAt => dateTime()();
  TextColumn get conversationId => text().nullable().named('channel_id')();

  // Highest acknowledged mailbox sequence id; fetches resume from here
  // after an app restart so old messages are not fetched again.
  IntColumn get lastCursor => integer().withDefault(const Constant(0))();

  // T21: set when this handle was created by an automatic OH failover
  // (the previous host node was unreachable). Surfaced on the channel
  // status page.
  DateTimeColumn get failedOverAt => dateTime().nullable()();
}

@DriftDatabase(
  tables: [
    Users,
    Channels,
    Messages,
    Peers,
    OutboundHandles,
    SessionTags,
    NodeScores,
    GroupChannels,
    GroupMembers,
    GroupPendingItems,
    GroupInvites,
    JoinAnswers,
    MessageReceipts,
    StoredPolicies,
    KeyBundles,
    UnsentInvites,
    ChatStates,
    ContactSigns,
    Pictures,
    StoredPieces,
    ChainCounters,
    Reactions,
    MessageWays,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  /// For tests: run against an in-memory executor instead of the device DB.
  AppDatabase.forTesting(super.executor);

  /// The schema every migration path has to arrive at. A constant so tests
  /// can enumerate the historic versions (`2 .. currentSchemaVersion - 1`)
  /// without an instance (T124).
  static const int currentSchemaVersion = 33;

  @override
  int get schemaVersion => currentSchemaVersion;

  @override
  MigrationStrategy get migration {
    return MigrationStrategy(
      onCreate: (Migrator m) async {
        await m.createAll();
      },
      onUpgrade: _atomic((Migrator m, int from, int to) async {
        // T124 (TD149): a device runs ONE onUpgrade(from, schemaVersion), so
        // every step below sees the database as the PREVIOUS steps left it —
        // not as the app of that version left it. `createTable` always uses
        // the CURRENT Dart schema, so a table (re-)created by an earlier step
        // already carries every column a later step would add: an unguarded
        // `addColumn` after such a step throws `duplicate column name`, and
        // because `user_version` is only bumped after a successful migration
        // that is a crash loop on every launch, not a one-off error.
        // Therefore EVERY `addColumn` carries a lower bound naming the version
        // at which the table stopped being (re-)created underneath it. The
        // multi-jump test in test/database/migration_test.dart runs
        // onUpgrade(v, schemaVersion) for every historic v and is the guard.
        if (from < 2) {
          await m.createTable(channels);
        }
        if (from < 3) {
          await m.createTable(peers);
        }
        if (from < 4) {
          // `peers` is created from the CURRENT schema above, which already
          // has node_id — only a database that already had the v3 table needs
          // the column added.
          if (from >= 3) {
            await m.addColumn(peers, peers.nodeId);
          }
        }
        if (from < 5) {
          // Destructive migration for dev: Recreate Channels table to match new schema
          // (deleteTable is DROP TABLE IF EXISTS — no try/catch: inside the
          // migration transaction a swallowed error could leave the rest of
          // the upgrade running in autocommit, T143).
          await m.deleteTable(channels.actualTableName);
          await m.createTable(channels);
        }
        if (from < 6) {
          // Add OH columns to Channels and create OutboundHandles table.
          // Only a database that already had the v5 `channels` table needs
          // them; below that the step above re-created the table from the
          // current schema, which has the columns. This used to be a
          // try/catch that swallowed the duplicate-column error (and, with
          // it, the second and third ALTER plus any unrelated failure).
          if (from >= 5) {
            await m.addColumn(channels, channels.counterpartOhEndpoint);
            await m.addColumn(channels, channels.counterpartOhId);
            await m.addColumn(channels, channels.counterpartOhPublicKey);
          }
          await m.createTable(outboundHandles);
        }
        if (from < 7) {
          // MS02: dedup, retry tracking and persistent fetch cursor
          await m.addColumn(messages, messages.messageId);
          await m.addColumn(messages, messages.retryCount);
          await m.addColumn(messages, messages.lastRetryAt);
          // `outbound_handles` is created from the CURRENT schema in the v6
          // step above, which already has last_cursor — only a database that
          // already had the v6 table needs the column added.
          if (from >= 6) {
            await m.addColumn(outboundHandles, outboundHandles.lastCursor);
          }
          // The global-unique message-id index from MS02 (idx_messages_message_id)
          // is replaced in v8 below by a per-conversation composite index, so
          // for fresh installs that started at v7 we still create the old one
          // here and drop it in the v8 step to keep the path uniform.
          await m.database.customStatement(
            'CREATE UNIQUE INDEX IF NOT EXISTS idx_messages_message_id '
            'ON messages (message_id)',
          );
        }
        if (from < 8) {
          // MS03/C1: scope dedup per conversation. Drop the global unique index
          // on message_id and replace it with a composite unique index on
          // (conversation_id, message_id) so the same sender message id can
          // recur across different channels and an empty/null id never
          // black-holes a channel.
          await m.database.customStatement(
            'DROP INDEX IF EXISTS idx_messages_message_id',
          );
          await m.createIndex(idxMessagesConvMessageId);
        }
        // The `to >= 9` guard keeps the per-step migration tests (which
        // simulate intermediate upgrades like 6 → 7) meaningful; in
        // production `to` is always the current schemaVersion.
        if (from < 9 && to >= 9) {
          // MS03: breaking crypto migration (Ed25519/X25519/AES-GCM, channel
          // key model v3). Old channels (shared-secret K_auth, old channel-id
          // scheme), their messages and the brainpool OH keypairs are
          // incompatible with the new protocol — destructive recreation
          // (testnet, spec section 7). Both sides re-create channels via a
          // fresh v3 QR code.
          for (final table in <TableInfo>[
            messages,
            channels,
            outboundHandles,
          ]) {
            // DROP TABLE IF EXISTS — a missing table is not an error.
            await m.deleteTable(table.actualTableName);
          }
          await m.createTable(channels);
          await m.createTable(messages);
          await m.createTable(outboundHandles);
          await m.createIndex(idxMessagesConvMessageId);
        }
        if (from == 9 && to >= 10) {
          // MS03b: per-channel ratchet state — non-destructive. Only DBs
          // already at v9 need the new column; older DBs received it through
          // the v9 table recreation above (createTable uses the current
          // schema).
          await m.addColumn(channels, channels.ratchetState);
        }
        if (from >= 3 && from < 11 && to >= 11) {
          // MS04: X25519 encryption public key of known peers (garlic hop
          // candidates) — non-destructive. DBs older than v3 receive the
          // column through createTable(peers) above (current schema).
          await m.addColumn(peers, peers.encryptionPublicKey);
        }
        if (from < 12 && to >= 12) {
          // MS05: reverse-garlic session state — non-destructive. The
          // session_tags table is new; the pending RGB column only needs
          // adding for DBs whose channels table predates this version (DBs
          // below v9 were recreated above with the current schema).
          await m.createTable(sessionTags);
          if (from >= 9) {
            await m.addColumn(channels, channels.pendingRgb);
          }
        }
        if (from < 13 && to >= 13) {
          // MS06: persisted R-ACK node scores — non-destructive.
          await m.createTable(nodeScores);
        }
        if (from < 14 && to >= 14) {
          // MS08: group chat — non-destructive. New group tables plus the
          // sender attribution column on messages (only needed for DBs whose
          // messages table predates this version; below v9 it was recreated
          // above with the current schema).
          await m.createTable(groupChannels);
          await m.createTable(groupMembers);
          await m.createTable(groupPendingItems);
          await m.createTable(groupInvites);
          await m.createTable(messageReceipts);
          if (from >= 9) {
            await m.addColumn(messages, messages.senderMemberId);
          }
        }
        if (from < 15 && to >= 15) {
          // T21: OH failover marker — non-destructive. DBs below v9 were
          // recreated above with the current schema.
          if (from >= 9) {
            await m.addColumn(outboundHandles, outboundHandles.failedOverAt);
          }
        }
        if (from < 16 && to >= 16) {
          // T42 multi-OH: full counterpart mailbox set (JSON array). Non-destructive.
          // The lower bound is 9, not 2: the v9 step above re-creates
          // `channels` from the current schema, which already declares
          // peer_oh_set. With `from >= 2` every v2..v8 database died here
          // with `duplicate column name: peer_oh_set` — the same crash T114
          // fixed for `direction` (TD149).
          if (from >= 9) {
            await m.addColumn(channels, channels.counterpartOhSet);
          }
        }
        if (from < 17 && to >= 17) {
          // T44 (QR v4): the channel is a keypair; the 32-byte channel secret
          // is now the source of truth (k_enc, identity and rendezvous keys are
          // derived from it). QR v3 is invalid without a migration path
          // (spec Decision 1) — existing channels cannot be upgraded and are
          // dropped so both sides re-pair with a fresh v4 QR. Destructive by design.
          for (final table in <TableInfo>[
            messages,
            channels,
            outboundHandles,
          ]) {
            // DROP TABLE IF EXISTS — a missing table is not an error.
            await m.deleteTable(table.actualTableName);
          }
          await m.createTable(channels);
          await m.createTable(messages);
          await m.createTable(outboundHandles);
          await m.createIndex(idxMessagesConvMessageId);
        }
        if (from < 18 && to >= 18) {
          // T114: message direction becomes an explicit column instead of the
          // two heuristics the chat screen used. Backfilled with EXACTLY those
          // heuristics so nothing on screen moves side:
          //   groups: incoming <=> status == received (the only writer of that
          //           status is insertIncomingIfNew, and no transition leads
          //           into or out of it, see MessageLifecycle)
          //   1:1:    incoming <=> sender_id == conversation_id (the channel id
          //           stands in for "them"; own rows carry the user's uuid)
          // The union of both is safe: an outgoing row can satisfy neither.
          // The `from < 17` step above DROPs and re-creates `messages` from
          // the CURRENT Dart schema, which already declares `direction` — so
          // adding it again would throw `duplicate column name: direction`
          // and, because `user_version` is only bumped after a successful
          // migration, put the app in a crash loop on every launch. Guarded
          // exactly like `senderMemberId` (v14) and `failedOverAt` (v15) are
          // guarded against their own recreate step. Verified: without the
          // guard `onUpgrade(16, 18)` throws, with it both 16 -> 18 and
          // 17 -> 18 pass (see migration_test).
          if (from >= 17) {
            await m.addColumn(messages, messages.direction);
          }
          // Only when `messages` predates the v17 re-creation: below that the
          // table was just re-created from the CURRENT schema, is empty, and
          // since v19 no longer has `sender_id` (T143) — the UPDATE would
          // throw `no such column` and crash-loop every v2..v16 database.
          if (from >= 17) {
            await m.database.customStatement(
              'UPDATE messages SET direction = ${MessageDirection.incoming} '
              'WHERE status = ${MessageStatus.received} '
              'OR sender_id = conversation_id',
            );
          }
        }
        if (from < 19 && to >= 19) {
          // T143 (TD155): `sender_id` meant three things depending on the row
          // and is dropped; the author is `direction` + `sender_member_id`
          // (see the column comment). Backfill rule per conversation type:
          //   outgoing rows (any type): sender_id was the local user's uuid
          //     -> nothing to keep, `direction` already says "me".
          //   incoming 1:1 rows: sender_id was the conversation id
          //     -> nothing to keep, the conversation IS the counterpart.
          //   incoming group rows (incl. groups left since): sender_id was
          //     the member id. MS08 has always written the same id into
          //     sender_member_id as well; copy it over for any row where
          //     that did not happen, so no group author is lost with the
          //     column.
          // Only a `messages` table that predates the v17 re-creation still
          // has `sender_id` (below that it came from the current schema, see
          // the v18 step) — hence `from >= 17`, like the v18 backfill.
          if (from >= 17) {
            // Group rows are recognised by `sender_id <> conversation_id`,
            // not by a join on group_channels: a group left with an earlier
            // version lost that row but kept its messages, and those authors
            // must survive too. An incoming 1:1 row always had
            // sender_id = conversation_id, so it can never match.
            await m.database.customStatement(
              'UPDATE messages SET sender_member_id = sender_id '
              'WHERE direction = ${MessageDirection.incoming} '
              'AND sender_member_id IS NULL '
              'AND sender_id <> conversation_id',
            );
            await m.dropColumn(messages, 'sender_id');
          }
        }
        if (from < 20 && to >= 20) {
          // Protocol 24: stored policy and bundle cache, two new tables —
          // non-destructive.
          await m.createTable(storedPolicies);
          await m.createTable(keyBundles);
        }
        if (from < 21 && to >= 21) {
          // T251: group invites still to be sent, a new table —
          // non-destructive.
          await m.createTable(unsentInvites);
        }
        if (from < 22 && to >= 22) {
          // Several admins: new columns on group_channels, non-destructive.
          // Below v14 the table was just created with them.
          if (from >= 14) {
            for (final column in [
              groupChannels.secondAdminSuggested,
              groupChannels.isOut,
              groupChannels.hasQueued,
              groupChannels.behind,
              groupChannels.inviterId,
              groupChannels.inviterChannel,
            ]) {
              await m.addColumn(groupChannels, column);
            }
          }
          // The admin flag follows the own entry from now on.
          await m.database.customStatement(adminFromOwnEntry);
        }
        if (from < 23 && to >= 23) {
          // Unread counts and drafts, and the mark of an unused code —
          // non-destructive. Below v17 `channels` was just created with it.
          await m.createTable(chatStates);
          await m.createIndex(idxMessagesConversationId);
          await m.createIndex(idxMessagesStatus);
          if (from >= 17) {
            await m.addColumn(channels, channels.openCode);
          }
          // What is there at the update counts as read.
          await m.database.customStatement(readAllStored);
        }
        if (from < 24 && to >= 24) {
          // The comparison of words — non-destructive. Below v17 `channels`
          // was just created with it.
          if (from >= 17) {
            await m.addColumn(channels, channels.pairing);
          }
        }
        if (from < 25 && to >= 25) {
          // Join answers kept until dealt with, a new table — non-destructive.
          await m.createTable(joinAnswers);
        }
        if (from < 26 && to >= 26) {
          // Where a name comes from — non-destructive. Below v17 `channels`
          // was just created with it, and is empty.
          if (from >= 17) {
            await m.addColumn(channels, channels.nameByHand);
            await m.database.customStatement(namesByHand);
          }
        }
        if (from < 27 && to >= 27) {
          // When an incoming message arrived — non-destructive. Below v17
          // `messages` was just created with it.
          if (from >= 17) {
            await m.addColumn(messages, messages.arrivedAt);
          }
        }
        if (from < 28 && to >= 28) {
          // Signs: a new table and a new column on messages, non-destructive.
          // Below v17 `messages` was just created with the column.
          await m.createTable(contactSigns);
          if (from >= 17) {
            await m.addColumn(messages, messages.readState);
            await m.database.customStatement(readBeforeSigns);
          }
        }
        if (from < 29 && to >= 29) {
          // Pictures: two new tables, non-destructive.
          await m.createTable(pictures);
          await m.createTable(storedPieces);
          await m.createIndex(idxPicturePiecesPicture);
        }
        // Step 29 creates the table as it is now, these columns included.
        if (from == 29 && to >= 30) {
          // What sending pictures counts.
          for (final column in [
            pictures.sent,
            pictures.stalled,
            pictures.fewest,
            pictures.single,
            pictures.nudges,
            pictures.nudgedAt,
          ]) {
            await m.addColumn(pictures, column);
          }
        }
        if (from < 31 && to >= 31) {
          // Resend counters in a table of their own. They were rows of
          // message_receipts and may lapse.
          await m.createTable(chainCounters);
          await m.database.customStatement(
            "DELETE FROM message_receipts WHERE message_id LIKE '#%'",
          );
        }
        if (from < 32 && to >= 32) {
          // Replies, reactions and the times of a message, non-destructive.
          // Below v17 `messages` was just created with the columns.
          await m.createTable(reactions);
          if (from >= 17) {
            for (final column in [
              messages.replyTo,
              messages.routedAt,
              messages.deliveredAt,
              messages.readAt,
            ]) {
              await m.addColumn(messages, column);
            }
          }
        }
        if (from < 33 && to >= 33) {
          await m.createTable(messageWays);
        }
      }),
    );
  }

  /// One row per chat with messages, read up to the newest one.
  static const String readAllStored =
      'INSERT INTO chat_states (conversation_id, read_up_to) '
      'SELECT conversation_id, MAX(id) FROM messages GROUP BY conversation_id';

  /// What was read before there were signs is never reported (1:1).
  static const String readBeforeSigns =
      'UPDATE messages SET read_state = 3 '
      'WHERE direction = ${MessageDirection.incoming} '
      'AND conversation_id IN (SELECT uuid FROM channels) '
      'AND id <= (SELECT c.read_up_to FROM chat_states c '
      'WHERE c.conversation_id = messages.conversation_id)';

  /// Every name there is was typed, except the placeholder.
  static const String namesByHand =
      "UPDATE channels SET name_by_hand = 1 WHERE label <> 'New contact'";

  /// Sets `is_admin` from the own member entry, in groups with a key.
  static const String adminFromOwnEntry =
      'UPDATE group_channels SET is_admin = (SELECT m.role IN (0, 2) '
      'FROM group_members m WHERE m.group_id = group_channels.group_id '
      'AND m.member_id = group_channels.my_member_id) '
      'WHERE key_epoch > 0 AND is_out = 0 AND EXISTS (SELECT 1 '
      'FROM group_members m WHERE m.group_id = group_channels.group_id '
      'AND m.member_id = group_channels.my_member_id)';

  /// Runs [body] and the `user_version` bump in ONE transaction (T143).
  ///
  /// drift runs `onUpgrade` without a transaction and writes `user_version`
  /// in a separate statement afterwards. A process killed in between (OOM,
  /// swipe-away, iOS watchdog during the table rewrite of a DROP COLUMN)
  /// left the database half-migrated at the OLD version, and the next launch
  /// re-ran steps that are not repeatable — `duplicate column name` for an
  /// `addColumn`, `no such column: sender_id` for the v18/v19 backfills — on
  /// every launch. SQLite DDL and `PRAGMA user_version` are transactional,
  /// so a kill now rolls the whole upgrade back and the next launch starts
  /// it again from the same `from`; drift's own version write afterwards
  /// writes the same value again.
  static OnUpgrade _atomic(OnUpgrade body) {
    return (Migrator m, int from, int to) => m.database.transaction(() async {
      await body(m, from, to);
      await m.database.customStatement('PRAGMA user_version = $to');
    });
  }

  static QueryExecutor _openConnection() {
    return driftDatabase(
      name: 'redpanda_db',
      native: const DriftNativeOptions(shareAcrossIsolates: true),
      web: DriftWebOptions(
        sqlite3Wasm: Uri.parse('sqlite3.wasm'),
        driftWorker: Uri.parse('drift_worker.js'),
      ),
    );
  }
}
