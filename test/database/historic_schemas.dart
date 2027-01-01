/// The historic DDL of every schema version this app ever shipped (T124,
/// TD149).
///
/// A device that has not opened the app for a while runs ONE
/// `onUpgrade(from, schemaVersion)` covering many steps, so every step has to
/// survive what the earlier steps did to the database. Testing that needs a
/// database that really looks like version `from` — reshaping a current
/// database with `ALTER TABLE ... DROP COLUMN` (what the per-step tests do)
/// cannot reach the old versions, whose tables were dropped and re-created
/// twice since.
///
/// [ddlForSchemaVersion] reconstructs the layout of version `v` by replaying
/// the v2 tables and then, in order, the delta each later version introduced —
/// including the destructive re-creations of v5, v9 and v17. The result is the
/// layout (tables, columns, indexes), not the byte-identical DDL a fresh
/// install would have emitted: column ORDER after an `ALTER TABLE ADD COLUMN`
/// differs from a `CREATE TABLE` that lists the column in the middle, which
/// nothing in a migration depends on. The statements are hand-written rather
/// than snapshotted, because drift's generated DDL is not in the repository at
/// those commits; they are derived from `lib/database/database.dart` at the
/// commit that introduced each version:
///
/// | v  | commit    | change                                              |
/// |----|-----------|-----------------------------------------------------|
/// | 2  | `ae0b0d3` | initial commit: users, channels (v2 shape), messages |
/// | 3  | —         | never declared by any commit; peers without node_id  |
/// | 4  | `5dbce06` | peers.node_id                                        |
/// | 5  | `b5c9c4d` | channels re-created (label/encryption/auth key)      |
/// | 6  | `1dd8043` | channels.peer_oh_*, outbound_handles                 |
/// | 7  | `9faf04c` | MS02 dedup/retry/cursor + global message-id index    |
/// | 8  | `81e2554` | per-conversation unique index                        |
/// | 9  | `469b01c` | MS03 destructive re-creation, Ed25519 key model      |
/// | 10 | `7147ba9` | channels.ratchet_state                               |
/// | 11 | `1b6856f` | peers.encryption_public_key                          |
/// | 12 | `14cfa40` | session_tags, channels.pending_rgb                   |
/// | 13 | `4ee7dad` | node_scores                                          |
/// | 14 | `97f462a` | MS08 group tables, messages.sender_member_id         |
/// | 15 | `c19475d` | outbound_handles.failed_over_at                      |
/// | 16 | `3b27ed8` | channels.peer_oh_set                                 |
/// | 17 | `02e1805` | T44 destructive re-creation, channels.channel_secret |
/// | 18 | `7b35f70` | T114 messages.direction                              |
/// | 19 | `05e9c4c` | T143 messages.sender_id dropped                      |
/// | 20 | `d436bdd1` | stored_policies, key_bundles                         |
/// | 21 | —         | unsent_invites                                       |
/// | 22 | —         | several admins: six columns on group_channels        |
/// | 23 | —         | chat_states, channels.open_code, indexes on messages |
/// | 24 | —         | channels.pairing                                    |
/// | 25 | —         | join_answers                                        |
/// | 26 | —         | channels.name_by_hand                               |
/// | 27 | —         | messages.arrived_at                                 |
/// | 28 | —         | contact_signs, messages.read_state                  |
/// | 29 | —         | pictures, picture_pieces                            |
/// | 30 | —         | six counting columns on pictures                    |
/// | 31 | —         | chain_counters                                      |
/// | 32 | —         | reactions, four columns on messages                 |
/// | 33 | —         | message_ways                                        |
///
/// Version 1 is deliberately absent: the initial commit already declares
/// `schemaVersion => 2`, so no build of this app ever wrote a v1 database, and
/// its shape (a `Contacts` table that the v2 step replaced with `channels`)
/// has never existed in this repository.
library;

const _v2 = <String>[
  'CREATE TABLE users ('
      'uuid TEXT NOT NULL UNIQUE, '
      'username TEXT NOT NULL, '
      'avatar_url TEXT NULL, '
      'public_key TEXT NULL, '
      'PRIMARY KEY (uuid))',
  'CREATE TABLE channels ('
      'uuid TEXT NOT NULL UNIQUE, '
      'username TEXT NOT NULL, '
      'private_key TEXT NULL, '
      'last_seen INTEGER NULL, '
      'is_online INTEGER NOT NULL DEFAULT 0, '
      'PRIMARY KEY (uuid))',
  'CREATE TABLE messages ('
      'id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
      'conversation_id TEXT NOT NULL REFERENCES channels (uuid), '
      'sender_id TEXT NOT NULL, '
      'content TEXT NOT NULL, '
      'timestamp INTEGER NOT NULL, '
      'status INTEGER NOT NULL, '
      'type INTEGER NOT NULL)',
];

/// `messages` as of v7 (MS02 columns), used by the v9 re-creation.
const _messagesV9 =
    'CREATE TABLE messages ('
    'id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
    'conversation_id TEXT NOT NULL REFERENCES channels (uuid), '
    'sender_id TEXT NOT NULL, '
    'content TEXT NOT NULL, '
    'timestamp INTEGER NOT NULL, '
    'status INTEGER NOT NULL, '
    'type INTEGER NOT NULL, '
    'message_id TEXT NULL, '
    'retry_count INTEGER NOT NULL DEFAULT 0, '
    'last_retry_at INTEGER NULL)';

const _outboundHandlesV9 =
    'CREATE TABLE outbound_handles ('
    'id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
    'oh_id TEXT NOT NULL, '
    'keypair_bytes BLOB NOT NULL, '
    'server_endpoint TEXT NOT NULL, '
    'expires_at INTEGER NOT NULL, '
    'channel_id TEXT NULL, '
    'last_cursor INTEGER NOT NULL DEFAULT 0)';

const _convMessageIdIndex =
    'CREATE UNIQUE INDEX idx_messages_conv_message_id '
    'ON messages (conversation_id, message_id)';

/// The DDL delta from version `v - 1` to version `v`.
const _steps = <int, List<String>>{
  3: <String>[
    'CREATE TABLE peers ('
        'address TEXT NOT NULL UNIQUE, '
        'average_latency_ms INTEGER NOT NULL DEFAULT 9999, '
        'success_count INTEGER NOT NULL DEFAULT 0, '
        'failure_count INTEGER NOT NULL DEFAULT 0, '
        'last_seen INTEGER NULL, '
        'PRIMARY KEY (address))',
  ],
  4: <String>['ALTER TABLE peers ADD COLUMN node_id TEXT NULL'],
  5: <String>[
    'DROP TABLE channels',
    'CREATE TABLE channels ('
        'uuid TEXT NOT NULL, '
        'label TEXT NOT NULL, '
        'encryption_key TEXT NOT NULL, '
        'authentication_key TEXT NOT NULL, '
        'last_seen INTEGER NULL, '
        'PRIMARY KEY (uuid))',
  ],
  6: <String>[
    'ALTER TABLE channels ADD COLUMN peer_oh_endpoint TEXT NULL',
    'ALTER TABLE channels ADD COLUMN peer_oh_id TEXT NULL',
    'ALTER TABLE channels ADD COLUMN peer_oh_public_key TEXT NULL',
    'CREATE TABLE outbound_handles ('
        'id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
        'oh_id TEXT NOT NULL, '
        'keypair_bytes BLOB NOT NULL, '
        'server_endpoint TEXT NOT NULL, '
        'expires_at INTEGER NOT NULL, '
        'channel_id TEXT NULL)',
  ],
  7: <String>[
    'ALTER TABLE messages ADD COLUMN message_id TEXT NULL',
    'ALTER TABLE messages ADD COLUMN retry_count INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE messages ADD COLUMN last_retry_at INTEGER NULL',
    'ALTER TABLE outbound_handles '
        'ADD COLUMN last_cursor INTEGER NOT NULL DEFAULT 0',
    'CREATE UNIQUE INDEX idx_messages_message_id ON messages (message_id)',
  ],
  8: <String>['DROP INDEX idx_messages_message_id', _convMessageIdIndex],
  9: <String>[
    'DROP TABLE messages',
    'DROP TABLE channels',
    'DROP TABLE outbound_handles',
    'CREATE TABLE channels ('
        'uuid TEXT NOT NULL, '
        'label TEXT NOT NULL, '
        'encryption_key TEXT NOT NULL, '
        'auth_private_key TEXT NULL, '
        'auth_public_key TEXT NOT NULL, '
        'peer_oh_endpoint TEXT NULL, '
        'peer_oh_id TEXT NULL, '
        'peer_oh_public_key TEXT NULL, '
        'last_seen INTEGER NULL, '
        'PRIMARY KEY (uuid))',
    _messagesV9,
    _outboundHandlesV9,
    _convMessageIdIndex,
  ],
  10: <String>['ALTER TABLE channels ADD COLUMN ratchet_state TEXT NULL'],
  11: <String>['ALTER TABLE peers ADD COLUMN encryption_public_key TEXT NULL'],
  12: <String>[
    'CREATE TABLE session_tags ('
        'tag TEXT NOT NULL, '
        'channel_id TEXT NOT NULL REFERENCES channels (uuid), '
        'created_at INTEGER NOT NULL, '
        'PRIMARY KEY (tag))',
    'ALTER TABLE channels ADD COLUMN pending_rgb TEXT NULL',
  ],
  13: <String>[
    'CREATE TABLE node_scores ('
        'node_id TEXT NOT NULL, '
        'success_count INTEGER NOT NULL DEFAULT 0, '
        'failure_count INTEGER NOT NULL DEFAULT 0, '
        'avg_latency_ms INTEGER NOT NULL DEFAULT 0, '
        'last_updated INTEGER NULL, '
        'PRIMARY KEY (node_id))',
  ],
  14: <String>[
    'CREATE TABLE group_channels ('
        'group_id TEXT NOT NULL, '
        'label TEXT NOT NULL, '
        'is_admin INTEGER NOT NULL DEFAULT 0, '
        'my_member_id TEXT NOT NULL, '
        'my_sign_seed TEXT NOT NULL, '
        'my_x25519_priv TEXT NOT NULL, '
        'key_epoch INTEGER NOT NULL DEFAULT 0, '
        'crypto_state TEXT NULL, '
        'pending_rotations TEXT NULL, '
        'created_at INTEGER NULL, '
        'PRIMARY KEY (group_id))',
    'CREATE TABLE group_members ('
        'group_id TEXT NOT NULL REFERENCES group_channels (group_id), '
        'member_id TEXT NOT NULL, '
        'display_name TEXT NOT NULL, '
        'oh_id TEXT NULL, '
        'oh_endpoint TEXT NULL, '
        'x25519_pub TEXT NOT NULL, '
        'role INTEGER NOT NULL, '
        'PRIMARY KEY (group_id, member_id))',
    'CREATE TABLE group_pending_items ('
        'id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
        'group_id TEXT NOT NULL REFERENCES group_channels (group_id), '
        'payload BLOB NOT NULL, '
        'received_at INTEGER NOT NULL)',
    'CREATE TABLE group_invites ('
        'group_id TEXT NOT NULL, '
        'group_name TEXT NOT NULL, '
        'admin_member_id TEXT NOT NULL, '
        'channel_id TEXT NOT NULL, '
        'received_at INTEGER NOT NULL, '
        'PRIMARY KEY (group_id))',
    'CREATE TABLE message_receipts ('
        'conversation_id TEXT NOT NULL, '
        'message_id TEXT NOT NULL, '
        'member_id TEXT NOT NULL, '
        'routed INTEGER NOT NULL DEFAULT 0, '
        'delivered INTEGER NOT NULL DEFAULT 0, '
        'PRIMARY KEY (conversation_id, message_id, member_id))',
    'ALTER TABLE messages ADD COLUMN sender_member_id TEXT NULL',
  ],
  15: <String>[
    'ALTER TABLE outbound_handles ADD COLUMN failed_over_at INTEGER NULL',
  ],
  16: <String>['ALTER TABLE channels ADD COLUMN peer_oh_set TEXT NULL'],
  17: <String>[
    'DROP TABLE messages',
    'DROP TABLE channels',
    'DROP TABLE outbound_handles',
    'CREATE TABLE channels ('
        'uuid TEXT NOT NULL, '
        'label TEXT NOT NULL, '
        'encryption_key TEXT NOT NULL, '
        'channel_secret TEXT NULL, '
        'auth_private_key TEXT NULL, '
        'auth_public_key TEXT NOT NULL, '
        'peer_oh_endpoint TEXT NULL, '
        'peer_oh_id TEXT NULL, '
        'peer_oh_public_key TEXT NULL, '
        'peer_oh_set TEXT NULL, '
        'last_seen INTEGER NULL, '
        'ratchet_state TEXT NULL, '
        'pending_rgb TEXT NULL, '
        'PRIMARY KEY (uuid))',
    'CREATE TABLE messages ('
        'id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
        'conversation_id TEXT NOT NULL REFERENCES channels (uuid), '
        'sender_id TEXT NOT NULL, '
        'content TEXT NOT NULL, '
        'timestamp INTEGER NOT NULL, '
        'status INTEGER NOT NULL, '
        'type INTEGER NOT NULL, '
        'message_id TEXT NULL, '
        'retry_count INTEGER NOT NULL DEFAULT 0, '
        'last_retry_at INTEGER NULL, '
        'sender_member_id TEXT NULL)',
    'CREATE TABLE outbound_handles ('
        'id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
        'oh_id TEXT NOT NULL, '
        'keypair_bytes BLOB NOT NULL, '
        'server_endpoint TEXT NOT NULL, '
        'expires_at INTEGER NOT NULL, '
        'channel_id TEXT NULL, '
        'last_cursor INTEGER NOT NULL DEFAULT 0, '
        'failed_over_at INTEGER NULL)',
    _convMessageIdIndex,
  ],
  18: <String>[
    'ALTER TABLE messages ADD COLUMN direction INTEGER NOT NULL DEFAULT 0',
  ],
  19: <String>['ALTER TABLE messages DROP COLUMN sender_id'],
  20: <String>[
    'CREATE TABLE stored_policies ('
        'id INTEGER NOT NULL, '
        'signed_policy BLOB NOT NULL, '
        'PRIMARY KEY (id))',
    'CREATE TABLE key_bundles ('
        'fingerprint BLOB NOT NULL, '
        'seq INTEGER NOT NULL, '
        'bundle_hash BLOB NOT NULL, '
        'keep_until INTEGER NOT NULL, '
        'signed_bundle BLOB NULL, '
        'updated_at INTEGER NOT NULL, '
        'PRIMARY KEY (fingerprint))',
  ],
  21: <String>[
    'CREATE TABLE unsent_invites ('
        'group_id TEXT NOT NULL, '
        'conversation_id TEXT NOT NULL, '
        'PRIMARY KEY (group_id, conversation_id))',
  ],
  22: <String>[
    'ALTER TABLE group_channels '
        'ADD COLUMN second_admin_suggested INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE group_channels ADD COLUMN is_out INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE group_channels '
        'ADD COLUMN has_queued INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE group_channels ADD COLUMN behind TEXT NULL',
    'ALTER TABLE group_channels ADD COLUMN inviter_id TEXT NULL',
    'ALTER TABLE group_channels ADD COLUMN inviter_channel TEXT NULL',
  ],
  23: <String>[
    'CREATE TABLE chat_states ('
        'conversation_id TEXT NOT NULL, '
        'read_up_to INTEGER NOT NULL DEFAULT 0, '
        'draft TEXT NULL, '
        'PRIMARY KEY (conversation_id))',
    'ALTER TABLE channels ADD COLUMN open_code INTEGER NOT NULL DEFAULT 0',
    'CREATE INDEX idx_messages_conversation_id ON messages (conversation_id)',
    'CREATE INDEX idx_messages_status ON messages (status)',
  ],
  24: <String>['ALTER TABLE channels ADD COLUMN pairing TEXT NULL'],
  25: <String>[
    'CREATE TABLE join_answers ('
        'group_id TEXT NOT NULL, member_id TEXT NOT NULL, '
        'conversation_id TEXT NOT NULL, handshake BLOB NOT NULL, '
        'received_at INTEGER NOT NULL, '
        'PRIMARY KEY (group_id, member_id))',
  ],
  26: <String>[
    'ALTER TABLE channels ADD COLUMN name_by_hand INTEGER NOT NULL DEFAULT 0 '
        'CHECK (name_by_hand IN (0, 1))',
  ],
  27: <String>['ALTER TABLE messages ADD COLUMN arrived_at INTEGER NULL'],
  28: <String>[
    'CREATE TABLE contact_signs ('
        'conversation_id TEXT NOT NULL, last_online_at INTEGER NULL, '
        'asked_at INTEGER NULL, told_at INTEGER NULL, '
        'released_at INTEGER NULL, unanswered INTEGER NOT NULL DEFAULT 0, '
        'memory TEXT NULL, PRIMARY KEY (conversation_id))',
    'ALTER TABLE messages ADD COLUMN read_state INTEGER NOT NULL DEFAULT 0',
  ],
  29: <String>[
    'CREATE TABLE pictures (conversation_id TEXT NOT NULL, id TEXT NOT NULL, '
        'outgoing INTEGER NOT NULL CHECK (outgoing IN (0, 1)), '
        'message_id TEXT NOT NULL, key BLOB NULL, size INTEGER NOT NULL, '
        'piece_count INTEGER NOT NULL, piece_size INTEGER NOT NULL, '
        'sha256 BLOB NOT NULL, state INTEGER NOT NULL, pieces BLOB NOT NULL, '
        'last_at INTEGER NOT NULL, step INTEGER NOT NULL DEFAULT 0, '
        'created_at INTEGER NOT NULL, '
        'tell INTEGER NOT NULL DEFAULT 0, '
        'waited INTEGER NOT NULL DEFAULT 0, turn INTEGER NOT NULL DEFAULT 0, '
        'PRIMARY KEY (conversation_id, id, outgoing))',
    'CREATE TABLE picture_pieces (id INTEGER NOT NULL PRIMARY KEY '
        'AUTOINCREMENT, conversation_id TEXT NOT NULL, '
        'picture_id TEXT NOT NULL, piece_index INTEGER NULL, '
        'sealed BLOB NOT NULL, received_at INTEGER NOT NULL)',
    'CREATE INDEX idx_picture_pieces_picture ON picture_pieces '
        '(conversation_id, picture_id)',
  ],
  30: <String>[
    'ALTER TABLE pictures ADD COLUMN sent INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE pictures ADD COLUMN stalled INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE pictures ADD COLUMN fewest INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE pictures ADD COLUMN single INTEGER NOT NULL DEFAULT 0 '
        'CHECK (single IN (0, 1))',
    'ALTER TABLE pictures ADD COLUMN nudges INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE pictures ADD COLUMN nudged_at INTEGER NOT NULL DEFAULT 0',
  ],
  31: <String>[
    'CREATE TABLE chain_counters (conversation_id TEXT NOT NULL, '
        'member_id TEXT NOT NULL, resends INTEGER NOT NULL DEFAULT 0, '
        'heard_at INTEGER NULL, PRIMARY KEY (conversation_id, member_id))',
  ],
  32: <String>[
    'CREATE TABLE reactions (conversation_id TEXT NOT NULL, '
        'target_id TEXT NOT NULL, member_id TEXT NOT NULL, '
        'kind INTEGER NOT NULL, sent_at_ms INTEGER NOT NULL, '
        'reaction_id TEXT NOT NULL, arrived_at INTEGER NOT NULL, '
        'PRIMARY KEY (conversation_id, target_id, member_id))',
    'ALTER TABLE messages ADD COLUMN reply_to TEXT NULL',
    'ALTER TABLE messages ADD COLUMN routed_at INTEGER NULL',
    'ALTER TABLE messages ADD COLUMN delivered_at INTEGER NULL',
    'ALTER TABLE messages ADD COLUMN read_at INTEGER NULL',
  ],
  33: <String>[
    'CREATE TABLE message_ways (id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
        'conversation_id TEXT NOT NULL, message_id TEXT NOT NULL, '
        'attempt_id TEXT NOT NULL, way INTEGER NOT NULL, '
        'handed_over_at INTEGER NOT NULL, entry_id TEXT NULL, '
        'station_ids TEXT NOT NULL, mailbox_id TEXT NOT NULL, '
        'host_id TEXT NULL, '
        'ends_at_host INTEGER NULL CHECK (ends_at_host IN (0, 1)), '
        'asks_receipt INTEGER NOT NULL CHECK (asks_receipt IN (0, 1)), '
        'via_reply_path INTEGER NOT NULL CHECK (via_reply_path IN (0, 1)), '
        'status INTEGER NULL, server_time_ms INTEGER NULL, '
        'answered_at INTEGER NULL, picked_up_at INTEGER NULL, '
        'picked_up_bounded INTEGER NULL CHECK (picked_up_bounded IN (0, 1)), '
        'UNIQUE (conversation_id, message_id, attempt_id, way))',
  ],
};

/// The lowest schema version a real database can have (see the library doc).
const int oldestReachableSchemaVersion = 2;

/// The DDL that reproduces the layout of schema [version], in order.
List<String> ddlForSchemaVersion(int version) {
  assert(version >= oldestReachableSchemaVersion);
  return <String>[..._v2, for (var v = 3; v <= version; v++) ..._steps[v]!];
}
