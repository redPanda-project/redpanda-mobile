# CLAUDE.md

Where things are: `.claude/skills/repo-mapper/map/_index.md`. How to build and run: `docs/development.md`.

Read before touching what they cover:

- `docs/life-of-a-message.md`: the way of a message.
- `docs/never-copy-or-turn-back.md`: key state. Copying or restoring it breaks chats.
- `packages/redpanda_light_client/lib/src/crypto/README.md`: cryptography. Primitives only behind its adapters
  (enforced); golden bytes are never re-recorded to turn a test green; the crypto registry is never edited here.

## Anonymity and security come first

Only the project owner changes these rules.

1. No node may ever know a mailbox of the sender **and** one of the recipient, not even through a return path, a
   tag or a field that travels along.
2. No node sees content or names.
3. No node tells others which phones are connected to it, or the address of a hidden node.

Contacts are trusted. Nodes, their operators and the lines between them are not.

**Who learns what.** The most each of them may learn:

| | May learn | Never |
|---|---|---|
| Entry node (the phone connects to it) | the phone's address, when it is connected, when and how much it sends and receives | the recipient's mailbox |
| Relay | the node before, the node after | where the path begins or ends, a mailbox |
| Last relay, node passing a deposit on | the node before, the recipient's mailbox | anything else about the sender's side |
| Node with the own mailbox | the phone's address, the mailboxes it keeps, when they are fetched, when and how much arrives | whose messages they are |
| Node with the contact's mailbox | that mailbox, the node before, when and how much arrives | a mailbox or an address of the sender |
| Directory (DHT) node | a key that changes daily, the node before, when it is asked | who stores or searches, a mailbox |
| Observer of a line | that the two ends talk, when and how much | the kind of a message, a mailbox |
| Two nodes together | what each of them knows, and what the times suggest | a shared value which joins the two sides |

**Before changing what is sent, passed on, stored or logged:**

- Fill in this table for before and after, prior to writing code. It goes into the PR as a section `Who learns what`;
  a PR without it is not merged. If it would show a gap which is not published yet, open no PR and tell the owner
  privately.
- A fresh reviewer looks at this question only and tries to break the three rules. The normal review does not
  replace that.

**Stop and ask the owner privately, before building or merging,** if a rule is broken, even slightly or "as it is
today" already; if anybody learns more than before; or if a departure from a specification costs protection, even if
there seems to be no other way. Put it first, in plain words with an example, and bring at least one solution without
the drawback. "By design", "accepted", "acceptable" and "low" are reasons to ask, not results. Never leave it only in
a list of limits. This also holds when the owner asked for the change: say so and offer a better way.

**Known exceptions, to be removed.** They are no precedent:

- The return path of a receipt shows the sender's mailbox to the last relay, to nodes passing the deposit on and to
  the node with the recipient's mailbox (rule 1).
- Nothing keeps the mailboxes of both sides from lying on the same node (rule 1).
- The entry node can also be the last relay. It then sees the phone's address and the recipient's mailbox, and with a
  receipt the sender's mailbox too (rule 1).
- A directory search shows the node that answers it the directory key of the chat and the mailbox of the searcher. If
  both sides ask the same node, it can connect them (rule 1). The answer lies readable in the searcher's mailbox, so
  the mailbox nodes of both sides can compare the key in it.
- All members of a group get the same ciphertext, so a node with two of their mailboxes can tell that they belong to
  the same group.
- With too few relays known, a message takes fewer stops, down to the entry node alone (rule 1).
- The visible length of a packet shrinks with each layer and shows roughly how far it still has to go.
- Protocol 23: the handshake does not prove the identity of the node, and the directory key of a chat stays the same.

The list names what is published, mostly in the
[threat model](https://github.com/redPanda-project/docs/blob/main/docs/threat_model.adoc), and is not complete. Speak
up about old weaknesses too, documented or not. Report a gap which is not published to the owner privately, not in an
issue, commit, comment, test name or PR.

## Before every push

Run `tool/pre_push_validation.sh` (format, analysis and unit tests of package and app; skill
`.claude/skills/pre-push-validation/SKILL.md`). A pass is exit code 0 and the last line `PRE_PUSH_VALIDATION_OK`;
never pipe the script, a pipe swallows the exit code. E2E suites are not needed before a push: CI runs a short
selection on every PR into `main`, all of them nightly and on demand
(`gh workflow run flutter_ci.yml --ref <branch>`). Use `--with-e2e` for what the selection does not cover, and always before
a push that no PR run covers.

No PR is merged before Flutter CI, the E2E selection included, is green on its head commit. GitHub does not
enforce this, so check it.

## While working

- `tool/t some_test`, `tool/t --changed`, `tool/t --compile` (analysis only); log in `.t/test.log`. It does not
  run `e2e` or `lab` tests and does not check formatting.
- After a change to commands between app and worker also run `isolate_command_recovery_test` and
  `worker_command_fields_test`.
- Run `flutter pub get` in `packages/redpanda_light_client` too, not only at the root: a stale package config
  shows dozens of false errors.
- `dart run build_runner build --delete-conflicting-outputs` regenerates `lib/database/database.g.dart`. On
  `InvalidOutputException` delete `.dart_tool/build/asset_graph.json` and build again.
- Never edit generated code (`*.g.dart`, `lib/src/generated/`): change the `.proto` and run
  `tool/generate_protos.sh`. `protos/client/` is owned here, the other `.proto` files come from redpandaj
  (`tool/sync_protos.sh`).
- CI format-checks whole directories, and `info` lints fail `flutter analyze`.

## Rules

- A new test must have been seen red without the change it checks. No mutation testing by hand.
- Tests wait for a condition (`test/helpers/wait_for.dart`), not for a time.
- Parts under 500 lines of product code.
- After each feature one small clean-up; the PR says how many lines were added and removed.
- No task numbers in comments.
- `tool/check_guards.sh` (run by CI) limits large files, screens using the database and tests using the
  protocol 23 plaintext switch, and checks that paths named in the guides exist. Baseline:
  `tool/guards_baseline.txt`.
- Screens use `lib/repositories/` and `lib/services/`, not `package:redpanda/database/`, `package:drift` or
  `dbProvider`. The screens which still do are listed in the baseline.

## Recipes

### New kind of message
"nothing" means that no test or compiler warns.

1. Field in `protos/client/channel_message.proto`, then `tool/generate_protos.sh` (nothing).
2. Type in `lib/src/domain/`, fields in `ChannelMessage.encode`/`decode` and `MessageBody` with `==` (nothing).
3. Sending: `_sendToChannel` and `_sendToGroup` each build a `ChannelMessage` (nothing).
4. Receiving 1:1: `_processItem`. Group: `_handleGroupItem` and the buffer drain `_drainGroupBuffer`; both build
   the event with `_incoming` (nothing).
5. A new `StateUpdate` answers `batchChannelId` (compiler) and gets a `case` in `MessageSyncService._store`
   (nothing, only a debug line). If it may be left out of a failed batch: `_persistBatch` (nothing).
6. Storing: `messageBodyOf`, `_bodyColumns`, `insertIncomingIfNew` (it rebuilds group bodies), `MessageType`
   with `inChat`, `isFromPerson`, `fromPersonSql` (nothing: no preview, no unread count).
7. Sending again: `OutboxService._sendRow` and `_attempt` (nothing).
8. Preview and notice: `ConversationPreviewRepository.watchLastMessages`, `NewMessageHost` (nothing).
9. Old apps skip an unknown field and show what is left, for a text-less message an empty bubble (nothing).

Paths of 1 to 4 are in `packages/redpanda_light_client/`.

### New table
1. Table class and `@DriftDatabase` list in `lib/database/database.dart`; run build_runner.
2. Raise `currentSchemaVersion`, add an `if (from < N)` step (`migration_test`).
3. DDL of the new version in `test/database/historic_schemas.dart` (nothing), table name in `_fixtures` of
   `migration_fixtures_test`, new number in the version test (`migration_test`).
4. Delete its rows with the contact (`MessageSyncService._delete`) and with the group
   (`GroupRepository.deleteGroup`), or list it with a reason (`delete_leaves_nothing_test`).
5. Key state? Then `docs/never-copy-or-turn-back.md` (nothing).

### New setting
1. A key in `SharedPreferences`, read and written by a service such as `lib/services/sign_settings.dart`.
2. The switch in `lib/screens/settings/settings_screen.dart`.
3. If the network worker needs it: a command (below), and hand it over at start too (nothing).
4. Tests use `SharedPreferences.setMockInitialValues`. Say in the PR what an old install gets (nothing).

### New command to the worker
1. `CmdX` in `lib/src/client/isolate_protocol.dart` with its `recovery` (compiler).
2. Method in `client_facade.dart` (compiler: every client and fake), sent by `isolate_client.dart`.
3. A branch in the worker, same file (`worker_command_fields_test`).
4. A sample in `isolate_command_recovery_test`; `reestablishedOnWorkerReady` also needs the replay
   (same test).

## Flutter version

The truth is `flutter-version:` in `.github/workflows/flutter_ci.yml`, now **3.50.4 (Dart 3.14.4)**. The pin in
`emu_duo_e2e.yml` and your local toolchain must match it (the pre-push script and CI check). Bumping it is one PR:
both workflows, this line, the pre-push skill, the local toolchain and the resulting reformat. Nothing tells when
the pin gets old, so compare it with the latest stable now and then:
`curl -fsSL https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json | jq -r '.current_release.stable as $h | [.releases[] | select(.hash==$h and .channel=="stable")][0].version'`
