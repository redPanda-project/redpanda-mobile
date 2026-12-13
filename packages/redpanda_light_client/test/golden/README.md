# Golden tests — today's cryptographic bytes (T189, MS-CA phase 1)

These tests pin the bytes the light client puts on the wire and into its
persisted state. They were written on `main` = `4f7f329`, before the
cryptography moved behind ports, and must stay **unchanged and green** through
every step of that refactoring. A red golden test means the bytes changed.

They run in the default test run (`flutter test`, no tag) in a few seconds.
The fixtures are found with the package root or the repository root as
working directory.

One golden test lives in the app, because the app generates keys itself:
`test/golden/group_service_keys_golden_test.dart` (repository root) pins the
form of what `GroupService.createGroup` / `acceptInvite` persist and hand to
the light client. The same rules apply to it.

## Rules

- No reference to `CryptoUtils`, its key-pair types or its exception, and no
  import of `test/helpers/**`. Helpers live in `support/`.
- The reference cryptography (`support/reference_crypto.dart`) calls
  `package:cryptography` (X25519, Ed25519, AES-256-GCM) and `package:crypto`
  (SHA-256, HMAC) directly. HKDF is written out from RFC 5869. Labels, salts
  and AADs are hard-coded in the reference, not read from the code under test.
- Fixed inputs only. The wall clock appears in one bounded check (expiry of
  a reverse garlic block). Real randomness is asserted on only by the
  **random** checks below, each of which fails on correct code with a
  probability of at most 2^-64 (bounds in `support/randomness.dart`) — a red
  one is a finding, not a flake.
- A failed decryption is asserted through `support/auth_failure.dart`, which
  names no exception class of the code under test.
- `KeyPair` has no stable accessor for its private halves. The one place
  that reads them (`privateHalvesOf` in `support/randomness.dart`) does so
  dynamically and accepts the shape of `main` and a pair of typed keys
  (`.privateKey.bytes`); anything else fails loudly.
- The app's golden test follows the same rule: it imports nothing from the
  app's `test/helpers/**`. Its in-memory database and its stand-in for the
  light client (the six members of `RedPandaClient` that `createGroup` /
  `acceptInvite` use; any other call fails the test) are in the test file.
- Existing test files, fixture files and fixture values are not changed.
  What is added later goes into new test files with new fixture files (or
  as new tests without fixture keys into an existing file).

### The unchanged check

A step of the refactoring has left the golden tests alone when this prints
nothing — run from the **repository root**, with **both** paths (the package's
directory and the app's), against the current tip of the golden branch:

```sh
git diff ms-ca-p1-01-goldtests -- packages/redpanda_light_client/test/golden test/golden
```

`git diff <ref> -- test/golden` alone means a different directory depending
on where it is run and misses one of the two.

## Techniques

- **fixed** — fixed inputs, exact expected bytes (computed by the reference
  and, where marked, also stored in the fixture).
- **frozen** — bytes produced on `main` and stored in a fixture; the code must
  open or verify them to the exact fixed plaintext.
- **reference** — output with internal randomness (ephemeral keys, nonces) is
  opened by the reference and its layout checked byte for byte.
- **random** — what "reference" cannot see: it opens whatever nonce or
  ephemeral key the output carries, so a constant, a reused or a derived one
  would pass. These tests call the same operation several times (or the same
  step from the same stored state) and require the drawn values to differ
  pairwise, not to be fillers, and private keys to be kept as drawn (not
  clamped, not derived from another key).

## What each file pins

| File | Format | Pins |
| --- | --- | --- |
| `transport_link_golden_test.dart` | (a) transport, protocol 23 | **fixed**: both keys of `GcmFramedCodec.deriveForInitiator` (salt = smaller / larger verify key), first client frames byte-exact, counter nonce, 32 KiB split. **frozen**: reference-built node frames open. **reference**: `ActivePeer` handshake against a scripted node with fixed keys (`support/reference_node.dart`) — the node derives the keys from the client's ephemeral key, the client's frame stream is byte-exact, the client accepts reference-sealed frames and drops one under the wrong key. `NodeId.fromVerifyKey`. **random**: `KeyPair.generate` (two independent keys, public halves match the private ones, X25519 key not derived from the Ed25519 seed, private key kept as drawn), `NodeId.random`, the ephemeral key of each connection. |
| `garlic_onion_golden_test.dart` | (b) garlic | **reference**: every layer peeled (X25519, HKDF salt = ephemeral key, info `flaschenpost-v2`, AAD = hop node id), cell 2048, header, padding, for plain / tagged / acked deliver, record store, record lookup, a full cell and the deepest path (23 hops). **fixed**: layout constants, return-path block, reverse garlic block. **frozen**: reply onion built from a stored reverse garlic block. **random**: ephemeral key and nonce of every layer (within a packet and across packets), packet id, padding, `RgbBuilder` session tag. |
| `ratchet_e2e_golden_test.dart` | (c) 1:1 | **fixed**: bootstrap (root, boot key pair, boot chain) and the creator state JSON. **reference**: every envelope and state change of a conversation with out-of-order messages and DH ratchet steps; `MessageCryptoV4.seal`, `MessageCryptoV3.encrypt`. **frozen**: stored states load, re-serialise identically and decrypt stored envelopes. **random**: the joiner's ratchet key and the fresh key of a DH ratchet step (different on every run from the same stored state, persisted as drawn), the nonce of `encrypt`, `MessageCryptoV4.seal`, `MessageCryptoV3.encrypt`. |
| `group_e2e_golden_test.dart` | (d) groups | **fixed**: epoch install (outer key, chain seeds, state JSON, archive), reference-built v5 envelopes byte-exact. **reference**: `encrypt` opened, sender signature exact, `seal` opened. **frozen**: stored sessions and envelopes of `main`, boxes of `main` and of the reference. **random**: inner and outer nonce of `encrypt` (distinct from each other and per envelope), ephemeral key and nonce of `seal`. |
| `group_rotation_golden_test.dart` | (d) groups, client | **reference**: `rotateGroupKey` — sealed box, framing `[4 len][control][sig]`, exact admin signature, installed state. **frozen + fixed**: a member client installs the box `main` sealed and one the reference sealed; a rotation not signed by the admin is dropped. **random**: group secret per rotation, ephemeral key and nonce per box. |
| `mailbox_auth_golden_test.dart` | (e) mailbox requests | **fixed**: `OHKeypair` signature per signing-bytes layout (register / renew, fetch, ack, subscribe). **reference**: the requests `RedPandaLightClient` sends, captured by the scripted node; signature exact over the independently rebuilt signing bytes. **random**: `OHKeypair.generate` seed. |
| `channel_derivations_golden_test.dart` | (f) channel secret | **fixed**: `authSeed`, `kEnc`, `recordSeed`, `participantId`, `recordPublicExport`, `rendezvousKademliaId`, `Channel.fromSecret`, record plaintext layout, `signContent` signature. **reference**: `encryptRecordContent`, `buildSignedRecord`, `RendezvousManager.buildSignedStore`. **frozen**: record contents and a published store of `main` resolve. **random**: record nonce per content, `Channel.generate` secret. |
| `decrypt_failure_golden_test.dart` | error contract of (a), (c), (d), (f) | **fixed**: a tag that does not verify — `MessageCryptoV3.decrypt`, `MessageCryptoV4.open`, `RatchetSession.decrypt`, `GroupCryptoSession.decrypt` (outer and inner layer) and `unseal`, `ChannelRendezvous.decryptRecordContent`, `GcmFramedCodec.decrypt` (also a replayed / reordered frame) — fails through the future with an `Exception` whose message is today's (`GCM authentication failed`, `unexpected GCM frame nonce (expected counter N)`), and moves no state. **fixed**, client: `RedPandaLightClient.fetchMessages` on a group mailbox batch that mixes boxes sealed for a foreign key / another group and envelopes with a broken outer or inner tag with good items, and on a 1:1 batch with tampered v4 and foreign v3 envelopes — the fetch completes, the good messages are delivered in order and the good rotation is installed. |
| `replay_vectors_golden_test.dart` | replay data | **fixed**, without code under test: the random draws of `fixtures/replay_vectors.json` are cut from `Random(seed)` in the recorded order and sizes and sit where the formats put them. |
| `ratchet_skipped_golden_test.dart` | (c) 1:1, skipped keys | **reference**: a DH ratchet step while messages of the old receiving chain are missing (bob read only a0 when a3 with PN = 3 arrives) — the keys of a1, a2 are stored under the OLD sender key with counters 1, 2, the whole state after the step is what the reference derives, the late messages are served and the entries consumed; a new-chain message whose counter equals a stored old-chain counter is not mistaken for it; a skipped key on a non-bootstrap chain. **frozen**: the states of `main` before and after that step and its envelopes — the state before performs the step and stores the same keys, the state after serves the late messages byte for byte as `main` did. **fixed**: a message that fails after the DH step was computed (broken tag, other channel, changed ratchet key or PN) leaves `toJson()` unchanged and the genuine message still decrypts; gap limit on the new chain and on the old chain (PN): 513 refused with today's `RatchetException` message, 512 accepted with 512 stored keys. |
| `group_skipped_golden_test.dart` | (d) groups, skipped keys | **reference**: open skipped keys move into the archive on `installEpoch`, late messages are served from the archived store, a late message that skips counters stores them in the ARCHIVED chain, a gap in the new epoch at the same time; every state against the reference. **frozen**: sessions and envelopes of `main` along that sequence. **fixed**: a broken inner tag behind a gap stores nothing (current and archived epoch); only the exact epoch is looked up (`GroupUnknownEpochException` otherwise); gap of 513 refused, 512 accepted. |
| `replay_vectors_2_golden_test.dart` | replay data, scenario 2 | **fixed + reference**, without code under test: draws of `fixtures/replay_vectors_2.json` cut from `Random(seed)`; the reference re-derives the recorded states of the three DH ratchet steps (skipped keys of the old and the new chain) and of the group session before and after the rotation, and opens the envelopes. |
| `transport_limits_golden_test.dart` | (a) transport | **fixed**: receive limits of `GcmFramedCodec.decrypt` — a full node frame (12 + 32768 + 16) opens, an empty one (length 28, the smallest) opens to nothing and consumes its counter, length 27 and 32797 are a `FormatException` (`invalid GCM frame length: N`) as soon as the length field is read. **reference**: the `ActivePeer` handshake against a node whose verify key starts with `0000` and one whose key starts with `ffff` — both orderings of the HKDF salts, asserted per case, keys written out per ordering, client stream byte-exact, a frame under the swapped salts drops the connection. |
| `fixed_contracts_golden_test.dart` | small contracts | **fixed**: the sizes of channel format v4 as literals (below); `RpDiag.hash16` (SHA-256 prefix, known values); `OHKeypair.verify` and `ChannelRendezvous.verifyRecord` answer `false` for signatures, keys and contents of the wrong length and do not throw; `GarlicBuilder.encryptLayer` refuses a hop key that is not 32 bytes with an `ArgumentError` through the future. |

`decrypt_failure_golden_test.dart` also pins, through the client, the
framing check of a sealed control: a sealed rotation whose signature block
is 63 / 65 / 0 bytes long is dropped as bad framing before the verifier is
called, installs nothing, and the rest of the fetched batch is processed.
That test does not reach the verifier. The verifier contract on the
rotation path (a wrong-length input is "not valid", nothing is thrown) is
pinned by the two tests with a pinned admin id of 31 or 33 bytes: the
rotation installs nothing and the rest of the batch is processed.
Its client-level tests do **not** register the mailbox with the client
(`restoreOutboundHandle`): that starts the poll loop, whose own fetch could
take the scripted node's only batch. They assert that the node saw exactly
one fetch.

Sizes of channel format v4 and where each is pinned:

| Size | Literal in `fixed_contracts_golden_test.dart` | Value pinned in `channel_derivations_golden_test.dart` |
| --- | --- | --- |
| record plaintext | 996 (`plaintextLength`, `encodeEntries`, reference-opened content) | `constants.plaintextLength`, `record.plaintext.sha256` |
| record content | 1024 = 12 nonce + 996 + 16 tag (`recordSizeBytes`, `encryptRecordContent`, `buildSignedRecord`) | `constants.recordSizeBytes`, `record.contentByMain` |
| `authSeed`, `kEnc`, `recordSeed` | 32 | `authSeed`, `kEnc`, `recordSeed` |
| `recordPublicExport` | 64 | `recordPublicExport` |
| `participantId` | 32 | `participantId.creator` / `.joiner` |
| `rendezvousKademliaId` | 20 | `rendezvousKademliaId.today` / `.yesterday` |
| `Channel.id` | 64 lower-case hex characters | `channel.id` |
| record signature, signed digest | 64, over a 32-byte SHA-256 | `record.signContent.signature` |

A reading aid for `garlic_onion_golden_test.dart`: the two padding
assertions in `refPeelPacket` (`25 + bodyLength + padding == 2048` and
`padding == 2048 - 73 - outerCtLength`) restate how `padding` was computed
and cannot fail on their own. What fixes the position of the padding is the
line between them: `outerCtLength`, read from the packet at offset 69, must
equal `inner + 16 + (hops - 1) * 85`, and the layers must open at exactly
those offsets.

Not pinned: a revoke request (the proto exists, the client never sends one).

Not observable, hence not pinned by a **random** check: the private halves
of ephemeral keys (garlic layers, `seal`, the key exchange) — only their
public keys are on the wire, and a clamped private key has the same public
key. The replay vectors below pin those draws.

## Fixtures

`fixtures/<name>.json` belongs to `<name>_golden_test.dart`
(`support/golden_file.dart`). In a normal run the files are read-only.

They were recorded on unchanged `main` (`4f7f329`, `git status` clean under
`lib/`) on 2026-12-13 with

```sh
cd packages/redpanda_light_client
RP_GOLDEN_RECORD=1 flutter test test/golden   # record mode; ends RED by design
flutter test test/golden                      # must pass without the variable
```

Record mode stores instead of comparing, and for that reason a run in record
mode never passes: after writing its file every fixture fails the run with a
message naming the file, so a stray `RP_GOLDEN_RECORD=1` in a shell or in CI
cannot switch the comparisons off unnoticed. **Never record again to turn a
red golden test green.** A new fixture key is recorded by running only its test
file in record mode on a tree whose `lib/` equals the commit the bytes are
meant to pin; a second recording changes the frozen entries with internal
randomness and nothing else.

`ratchet_skipped.json` and `group_skipped.json` were recorded the same way,
each by running only its own test file in record mode, on a tree whose
`lib/` equals `main` = `4f7f329` (`git diff main -- packages/redpanda_light_client/lib lib`
empty), on 2026-12-13.

## Product API the golden tests call with raw bytes

The golden tests and the two generators are frozen, so every signature they
call is frozen with them. For most of the API that is unremarkable. The
entries below are the ones that take or return **key material as raw bytes**
— the places where a refactoring towards typed keys would like to change a
signature and cannot:

| API | Raw-byte parameters / results |
| --- | --- |
| `GroupCryptoSession.seal(List<int> plaintext, {required List<int> memberX25519Pub, required String groupId})` | X25519 public key |
| `GroupCryptoSession.unseal(List<int> payload, {required List<int> myX25519Priv, required String groupId})` | X25519 private key |
| `GroupCryptoSession.encrypt(List<int> plaintext, {required String myMemberIdHex, required List<int> mySignSeed})` | Ed25519 seed; member id (verify key) as hex |
| `GroupCryptoSession.installEpoch(int epoch, List<int> secret, List<String> memberIdsHex)` | group secret; member ids as hex |
| `GroupCryptoSession.decrypt(List<int>)`, `.empty(String)`, `.fromJson(String groupId, String json)`, `.toJson()` | persisted state holds chain and message keys as hex |
| `GroupRegistration(…, required List<int> mySignSeed, required List<int> myX25519Priv, …)`, `GroupMemberInfo(memberIdHex:, x25519PubHex:, …)` | Ed25519 seed, X25519 private key; public keys as hex |
| `KeyRotation(groupSecret:, keyEpoch:, members:, groupName:)`, `GroupControl.rotation(…).encode()` | group secret |
| `GarlicBuilder.encryptLayer(List<int> hopEncryptionPublicKey, List<int> hopNodeId, List<int> plaintext)` | X25519 public key of the hop |
| `GarlicHop(nodeId:, encryptionPublicKey:)` | X25519 public key of the hop |
| `OHKeypair.fromPrivateKeyBytes(Uint8List)`, `.privateKeyBytes`, `.publicKeyBytes`, `.sign(Uint8List)`, `.verify(Uint8List, Uint8List)` | Ed25519 seed, verify key, signature |
| `OHDescriptor(serverEndpoint:, handleId:, authPublicKey:)`, `OHRegistration(ohId:, keypair:, expiresAtMs:, channelId:)` | Ed25519 verify key |
| `KeyPair.generate()`, `.verifyKeyBytes`, `.publicKeyBytes` (and, read dynamically, the private halves — see Rules) | verify key; 64-byte public export |
| `NodeId.fromVerifyKey(List<int>)`, `.fromPublicKeyBytes(Uint8List)`, `.fromPublicKey(KeyPair)`, `.random()` | verify key, public export |
| `GcmFramedCodec.deriveForInitiator({required List<int> sharedSecret, required List<int> ourVerifyKey, required List<int> theirVerifyKey})` | X25519 shared secret, both verify keys |
| `GcmFramedCodec.nonceFromCounter(int)`, `.encrypt(List<int>)`, `.decrypt(List<int>)`, `.maxPlaintextPerFrame` | nonce |
| `RatchetSession.create({required List<int> channelKey, required bool isChannelCreator})`, `.encrypt(ChannelMessage, String)`, `.decrypt(List<int>, String)`, `.fromJson(String)`, `.toJson()` | channel key; persisted state holds root, chain, ratchet and message keys as hex (`rk`, `ownPriv`, `ownPub`, `remotePub`, `cks`, `ckr`, `skipped[].pub` / `.mk`) |
| `MessageCryptoV4.seal({required List<int> messageKey, required List<int> ratchetPublicKey, required int previousChainLength, required int chainCounter, required List<int> plaintext, required String channelId})`, `.open({required List<int> payload, required List<int> messageKey, required String channelId})`, `.parseHeader(List<int>)` → `.ratchetPublicKey` | message key, ratchet public key |
| `MessageCryptoV3.encrypt(ChannelMessage, List<int> channelKey, String channelId)`, `.decrypt(List<int> payload, List<int> channelKey, String channelId)` | channel key |
| `ChannelRendezvous.authSeed` / `.kEnc` / `.recordSeed` / `.recordPublicExport(List<int> channelSecret)`, `.participantId(List<int>, {required bool isCreator})`, `.rendezvousKademliaId(List<int>, int)` | channel secret in; seeds, keys and ids out |
| `ChannelRendezvous.encryptRecordContent(List<int> channelSecret, List<RendezvousEntry>)`, `.decryptRecordContent(List<int> channelSecret, Uint8List)`, `.buildSignedRecord(List<int>, List<RendezvousEntry>, int)`, `.signContent(List<int> channelSecret, Uint8List content, int timestampMs)`, `.verifyRecord(SignedRendezvousRecord)`, `SignedRendezvousRecord(timestampMs:, publicKey:, content:, signature:)` | channel secret; 64-byte export, signature |
| `Channel.fromSecret(String, List<int>, {required bool isCreator})`, `.generate(String)`, fields `channelSecret`, `encryptionKey`, `authPublicKey`, `authPrivateKey`, `ownParticipantId`, `id` | channel secret, `K_enc`, Ed25519 seed and verify key |
| `RedPandaLightClient.addChannelKeys(String channelId, List<int> encryptionKey, {required bool isChannelCreator})` | channel key |
| `RedPandaLightClient.registerGroup(GroupRegistration)`, `.rotateGroupKey(String, {members:})`, `GroupStateUpdate.cryptoStateJson` / `.pendingRotations` | see `GroupRegistration`; state as JSON, sealed boxes |
| `ReturnPathBlock(ackOhId:, ackSessionTag:, hops:)`, `ReverseGarlicBlock`, `RgbBuilder(HopSelector).build(ohId:)` → `.sessionTag`, `.hops` | tags, hop public keys |
| `RpDiag.hash16(List<int>)` | — (hash of public bytes) |
| app: `GroupChannelRow.mySignSeed` / `.myX25519Priv` / `.myMemberId`, `GroupMemberRow.x25519Pub` | keys as hex in the database row |

The steps that introduce typed keys keep these signatures and convert at
the boundary.

## Replay vectors with seeded randomness

`CryptoUtils._random` is `Random.secure()` with no seam, so on `main` outputs
with internal randomness cannot be pinned exactly. `fixtures/replay_vectors.json`
holds the complete outputs of one scenario that ran with a seeded generator
instead. Once a `RandomSource` port exists, a replay test (a later step) runs
the same scenario with the same random stream and requires byte equality.

The scenario is a library function: `runReplayScenario` in
`tool/generate_replay_vectors.dart`. It reports every step (name, inputs,
outputs) to a callback and knows nothing about the source of randomness. The
generator runs it on the patched tree; the replay test lives **outside this
directory**, in `test/crypto_core/` (this directory is frozen), imports it
with

```dart
import '../golden/tool/generate_replay_vectors.dart' show runReplayScenario;
```

installs its seeded `RandomSource`, runs the scenario and compares each
reported step with the JSON — outputs, and the sizes of the draws its source
handed out between two callbacks with `randomDraws`. It does not re-type the
scenario. (A step-wise replay of only the migrated formats, as long as not
all of them draw from the port, has to consume the other steps' recorded
draws itself; the full replay uses the function.)

How the vectors were generated (repo root, `lib/` clean before and after):

```sh
git apply packages/redpanda_light_client/test/golden/fixtures/replay_seeded_random.patch
( cd packages/redpanda_light_client &&
  RP_REPLAY_GENERATE=1 flutter test test/golden/tool/generate_replay_vectors.dart )
git checkout -- packages/redpanda_light_client/lib
git status --short packages/redpanda_light_client/lib   # must print nothing
```

The patch is documentation and is never committed to `lib/`. It replaces
`Random.secure()` by `Random(18901)` and reports the size of every
`CryptoUtils.randomBytes` call to a zone value. Without it the generator
refuses to write; it also refuses if the first step's public keys are not
the ones the reference derives from the first 64 bytes of `Random(18901)`.
Two runs produce the identical file.

### Contract for the replay test

- One `RandomSource` for the whole scenario, with
  `bytes(n) = List.generate(n, (_) => random.nextInt(256))` drawn from a single
  `dart:math` `Random(18901)` (`seed` in the JSON).
- The scenario is `steps` in order, each step awaited before the next, in one
  isolate. Per step: `name`, `inputs` (all fixed inputs), `outputs` (hex or
  JSON strings to compare), `randomDraws` (sizes of that step's draws).
- `randomDrawTrace` is the concatenation of all `randomDraws`: 77 draws,
  9385 bytes. **Order and size of the draws must not change**, including
  draws whose bytes are not visible on their own (padding, ephemeral keys).
- `randomStreamFirst64Bytes` tells a changed `dart:math` generator apart from
  a changed client.

Draw order per operation, as observed on `main`:

| Operation | Draws (bytes, in order) |
| --- | --- |
| `KeyPair.generate` | 32 Ed25519 seed, 32 X25519 private key |
| `OHKeypair.generate` | 32 Ed25519 seed |
| `NodeId.random` | 20 |
| `Channel.generate` | 32 channel secret |
| `ActivePeer` key exchange | 32 ephemeral X25519 private key |
| garlic layer (`encryptLayer`) | 32 ephemeral X25519 private key, 12 nonce |
| garlic packet (`build*`) | layers innermost first (deliver / record layer, then each FORWARD layer outwards), then 4 packet id, then padding to 2048 |
| `GarlicBuilder.buildPacket` | 4 packet id, padding to 2048 |
| `RgbBuilder.build` | 16 session tag |
| `RatchetSession.create` | creator: none; joiner: 32 ratchet private key |
| `RatchetSession.encrypt` | 12 nonce |
| `RatchetSession.decrypt` | none; with a DH ratchet step: 32 fresh ratchet private key |
| `MessageCryptoV3.encrypt`, `MessageCryptoV4.seal` | 12 nonce |
| `GroupCryptoSession.encrypt` | 12 inner nonce, 12 outer nonce |
| `GroupCryptoSession.seal` | 32 ephemeral X25519 private key, 12 nonce |
| `ChannelRendezvous.encryptRecordContent`, `buildSignedRecord` | 12 nonce |
| `RedPandaLightClient.rotateGroupKey` | 32 group secret, then one `seal` per other member in member-list order |

A private key drawn this way is used as drawn (the 32 bytes are the X25519
private key or the Ed25519 seed).

### What the vectors do not cover

The scenario covers the format-level operations of the table above and one
client operation, `rotateGroupKey`. **Draws made by `RedPandaLightClient`
itself around those operations are not in it**, so their order relative to
the format-level draws is not pinned by any vector:

- the ack session tag of an acked send and of a record lookup (16 bytes);
- the message id of a sent message, group message, channel ACK and group
  ACK (16 bytes);
- the 1:1 send path as a whole (message id, then the ratchet nonce, then the
  garlic layers), and likewise the group send path.

Their sizes are fixed by the formats (a tag is 16 bytes, a message id 16),
and each operation they surround is pinned on its own; only "message id
before envelope nonce" and the like could change unnoticed, which does not
change any byte's distribution on the wire.

Not in the vectors, because their randomness does not come from
`CryptoUtils.randomBytes`: the nonce of the signed mailbox requests and the id
of a new mailbox (`Random.secure()` in `redpanda_light_client.dart`), and the
hop choice of `HopSelector` (`Random()`). `RgbBuilder.build` contributes only
its session tag (its expiry is wall clock).

### Second scenario: out-of-order delivery

`fixtures/replay_vectors_2.json` — same schema, seed **29017** — is the
output of `runReplayScenario2` in `tool/generate_replay_vectors_2.dart`. The
first scenario delivers everything in order; this one pins, byte for byte,
what the skipped-key stores hold and how they are served:

- 1:1: a0, a2, a1 on the bootstrap chain; then DH ratchet steps in both
  directions while messages are missing — at alice with a key skipped on the
  new chain (b1 before b0), at bob with keys skipped on the old chain AND on
  the new one (a6 before a3, a4, a5), at alice with a key skipped on the old
  chain (b3 before b2) — and every late message afterwards;
- groups: a counter gap (e0, e3, then e2), a rotation through
  `GroupCryptoSession.installEpoch` with the key of e1 still open, a gap in
  the new epoch, and late messages to the archived epoch (e1 from the
  archived store, e4 advancing the archived chain).

Every step reports the persisted state(s) after it. A state carries
wall-clock fields (`ts` of a skipped key and of an archived epoch); the
scenario reports them as `0` (`withoutWallClock`), everything else in a
state is deterministic under the seeded stream. 29 draws, 428 bytes; a
receive step draws nothing unless it performs a DH ratchet step (32 bytes,
the fresh ratchet private key).

Generated like the first file, with its own patch (same change, other seed;
repo root, `lib/` clean before and after):

```sh
git apply packages/redpanda_light_client/test/golden/fixtures/replay_seeded_random_2.patch
( cd packages/redpanda_light_client &&
  RP_REPLAY_GENERATE=1 flutter test test/golden/tool/generate_replay_vectors_2.dart )
git checkout -- packages/redpanda_light_client/lib
git status --short packages/redpanda_light_client/lib   # must print nothing
```

The generator refuses to write without the patch, and if the joiner's
ratchet private key of the first step is not the first 32 bytes of
`Random(29017)`. Two runs produce the identical file. The existing
generator, patch and `replay_vectors.json` are untouched by the second
scenario. A replay test imports the scenario with

```dart
import '../golden/tool/generate_replay_vectors_2.dart' show runReplayScenario2;
```

and follows the contract above with `Random(29017)`; it compares the states
as reported (wall-clock fields already zeroed by the scenario).
`replay_vectors_2_golden_test.dart` checks the file against the reference
without any code under test.

### Where the replay tests are, and what a red replay means

The golden tests of this directory check both vector files for
self-consistency only; they run no production code against them. The tests
that do — production code under a seeded `RandomSource`, compared byte for
byte with the vectors — live in `test/crypto_core/replay_*_test.dart` and
exist from the transport / garlic step of the refactoring on (they need the
port) for `fixtures/replay_vectors.json`. Scenario 2
(`fixtures/replay_vectors_2.json`) is replayed by
`test/crypto_core/replay_out_of_order_test.dart` from the end-to-end step
(04) of the refactoring on; before that step no test runs production code
against it.

**A red replay test never leads to regenerating the vectors.** The vectors
are the bytes `main` produced; a replay that differs has found a change of
behaviour (a different byte, or a draw of another size or in another
order), and the code is what gets fixed. Once `CryptoUtils` is gone the
vectors *cannot* be regenerated at all — both patches apply to
`crypto_utils.dart` — and that is intended: from then on they are a record
of the old implementation, not an output of the new one.
