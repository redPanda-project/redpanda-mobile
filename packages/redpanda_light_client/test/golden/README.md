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
