# What must never be copied or turned back

A chat's keys move forward with every message. A second copy of that state, or an older one put back, does not
give an old version of the app: it gives **broken chats**. This page is about the owner's own data.

## What moves, in the database (`lib/database/database.dart`)

| State | Where | After an older copy is put back |
|---|---|---|
| Ratchet of a 1:1 chat | `channels.ratchet_state` | Used counters come again: the contact drops as many items as were sent since. With the confirmations which the app sends by itself, one received message since can already leave the chat silent both ways for good, two in the same direction always did in the tests (`test/services/old_database_test.dart`). |
| Sender chains and keys of a group | `group_channels.crypto_state`, `pending_rotations` | Own counters repeat and members drop the messages. Key changes made since are missing, so newer messages stay unread. |
| Reply paths and their tags | `channels.pending_rgb`, `session_tags` | A used path is used again; replies to newer paths are dropped. |
| Own mailboxes and read position | `outbound_handles` | Mailboxes given up since are asked again, newer ones are unknown here. |
| Waiting messages and resend bounds | `messages.status`, `chain_counters` | Messages already sent go out again. |
| Crypto policy and key bundles (protocol 24) | `stored_policies`, `key_bundles` | What was learned since is forgotten. |

Fixed secrets, among others `channels.channel_secret`, `encryption_key` and `auth_private_key`, and
`group_channels.my_sign_seed` and `my_x25519_priv`, do not move; every copy of them needs the same protection as the
original. Picture files lie outside the database;
`PictureFiles.cleanUp` deletes those without a row.

Nothing in the app notices that its database is old or a second copy. A message which cannot be decrypted is
logged and dropped. The way out is to remove the contact and pair again, or to be invited to the group again.

**Two copies running at once** drop each other's messages, and after a few turns one of the two is cut off for
good. They also share mailboxes: whichever fetches first takes the items, and what was confirmed to the node is
deleted there.

## What protects today

- **Android:** backup and device transfer are off (`android/app/src/main/AndroidManifest.xml`,
  `android/app/src/main/res/xml/data_extraction_rules.xml`, checked by `test/android_manifest_test.dart`).
- A half-run schema migration rolls back as a whole (`AppDatabase._atomic`).
- What was received is stored before it is confirmed and before the chat sends again (`ReceivedBatches`).

## What does not

- The own sending step is only reported to the app; the send does not wait until it is stored.
- **iPhone:** by default the database and the picture files are part of the iCloud and computer backup. Restoring
  one gives the state above. With "Include chats in iPhone backup" off (`lib/services/backup_setting.dart`) they are
  marked as excluded at every start, at every change and when the app goes to the background; a restore then brings
  the settings and, if it was on, the buffer of the field diagnostics, but no chats. Not covered: a backup made before the switch was turned off, and a journal file
  (`redpanda_db.sqlite-journal`, made and removed with each write) left by an app ended in the middle of a write,
  until the next start. The Documents folder is marked as well. Nothing of this was tried on a real iPhone.
- **Desktop:** the database is an ordinary file; nothing stops copying it.
- A new table with key state is not noticed by any test.

## Before a backup or a move to a new phone is built

A file copy of the database is not enough. Decide which of the two it is:

- **Move once:** the old device must stop for good before the new one starts, and the copy must be the last state.
- **Safety copy used later:** ratchets, sender chains, reply paths and mailboxes must not be restored as they are.
  Each chat and group needs a way to start new keys, which does not exist today and needs both sides to
  understand it.

In both cases: encrypt the file, swap the database before the app opens it and before the network starts, and
refuse a copy from a newer schema. Comments which say the state never leaves the device have to change with it.
