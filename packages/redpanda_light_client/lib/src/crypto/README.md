# Cryptography: the rules

Code comments citing `SPEC-crypto-agility` mean a document which is not published. The code, the registry and the
tests are what counts.

Paths below are relative to `packages/redpanda_light_client/` unless they start with `lib/` of the app.

## Layers

`lib/src/crypto/`: `api/` (ports and value types), `provider/` (adapters over `package:cryptography`,
`package:crypto` and `package:pqcrypto`), `suite/` (suites per layer, registry mirror, limits, root profiles),
`proto/` (strict codec of the identity and policy messages of `crypto.proto`), `policy/` and `identity/` (crypto
policy and identity bundles), `crypto_root.dart` (composition root).

The `pqcrypto` version is pinned exactly and raised only after reading its diff. Its own randomness is never used:
adapters draw from `RandomSource`.

## Import rule (enforced by `test/crypto_core/crypto_import_rule_test.dart`)

- Crypto packages and the names declared in `provider/` appear only under `provider/`: in the package (`lib/`,
  bin, `tool/`) and in the app (`lib/`, `integration_test/`, `tool/`).
- `api/` imports only the SDK; `suite/` only `api/` and `package:meta`; `proto/` only `api/` and `package:meta`;
  `policy/` also `suite/` and `proto/`; `identity/` also `policy/`.
- The protocol 24 link layer `lib/src/network/v24/` imports only these directories but `provider/`,
  `package:meta`, its own files and the SDK without `dart:io`.
- Under `lib/`, only `lib/src/generated/` imports the generated messages of `crypto.proto`: `proto/` is their one
  reader.
- Ids are not made from number literals in protocol code, and `algIdValue`/`suiteIdValue` stay in the crypto core.
- Only `crypto_root.dart` imports `provider/`; nobody exports it.
- A new dependency must be classified as crypto or non-crypto.
- Checked too: the root's public names, the `show` lists of the barrel and of `crypto_testing.dart`, the
  testing-only entry points, and every `Random()`/`Random.secure()` outside `provider/`.
- A library of these directories, or `crypto_root.dart`, may be exported only by the barrel (with `show` lists),
  `crypto_testing.dart`, and inside its own directory.

There is no exception list for imports and provider names; `Random` constructions outside `provider/` are capped
per file by count (`directRandomUses`). The test reads source text (directives and names), not resolved types.

## Using it

Protocol code imports `crypto_root.dart` (the app: the barrel, which shows only `crypto`, `CryptoRoot` and
`AeadAuthenticationException`) and takes `crypto.link` / `crypto.onion` / `crypto.e2e` (`.dh`, `.aead`, `.kdf`),
`crypto.signatures`, `crypto.random`, `crypto.digest`.

In tests, `overrideCryptoForTesting(CryptoRoot.standard(random: SeededRandomSource(seed)))` with
`tearDown(resetCryptoForTesting)`, imported from `package:redpanda_light_client/crypto_testing.dart` (the barrel
does not export them). `SeededRandomSource` and `RecordingRandomSource` are in
`test/crypto_core/support/test_random_sources.dart`. The override does not cross isolates.

## Not enforced

- Randomness the rule cannot see: a `Random` passed in from elsewhere, `dart:ffi` or the platform, crypto inside
  packages classified non-crypto (`uuid`), and a local path package classified non-crypto, which is not scanned
  (today the only path dependency is this package, which is). Some places draw from `dart:math` directly: the
  client, `lib/src/client/rendezvous_timing.dart`, `lib/src/garlic/hop_selector.dart` and the app's
  `lib/services/field_diagnostics.dart`; they are pinned by count. A generator behind another name (a typedef, a
  subclass) is not seen, and in a listed file a `Random()` can become a `Random.secure()` unnoticed.
- Lengths come from the ports at the migrated call sites by convention only. Literals remain, for instance the
  hop-key hex length in `hop_selector.dart`, the Ed25519 key length in `oh_descriptor.dart`, key and id checks in
  `group_control.dart`, and the channel-secret and participant-id lengths. The sizes of channel format v4 are
  constants of the format (`ChannelRendezvous`), not suite lengths;
  `test/crypto_core/channel_format_v4_suites_test.dart` fails if a suite no longer fits them.

## Protocol 24

- State: the signed policy and the verified key bundles live in the app's database (`stored_policies`,
  `key_bundles`), the judging in the network worker (`lib/src/client/crypto_state.dart`). The worker asks for a
  write with `PolicyStoreRequest`; the policy takes effect only after `confirmPolicyPersisted`
  (`CmdPolicyPersisted`), and the app never writes over anything but what the request names in `replaces`. None of
  this exists unless `RedPandaClient.keepsCryptoState`.
- On the wire it is off by default (`--dart-define=RP_PROTOCOL24=true`, tests `RP_PROTOCOL24`). On, the client
  dials protocol 24 only (`lib/src/network/v24/`, entered through `ActivePeer`); off, protocol 23 only, and that
  path stays as it is.
- Gate: nothing is dialled before `cryptoReady` (tests and the lab restore a state,
  `test/helpers/memory_crypto_store.dart`), never without a root to trust, and no stored hop key is used. A failed
  handshake writes nothing about a node to the peer repository before the node has authenticated itself.
- Seed pins: `--dart-define=RP_SEED_PINS=ip:port=<64 hex>,...` (`lib/src/network/seed_pins.dart`), IPv4 only; with
  pins every seed needs one and host names are not dialled.
- A new policy spreads over the standing connections (`lib/src/network/v24/policy_exchange.dart`); connections it
  no longer fits are replaced (`lib/src/network/v24/link_renewal.dart`): one with a refused suite at once within
  its time limit, the others one at a time. Connection set-up is timed with `tool/measure_handshake.dart`.

## Frozen bytes

`test/golden/` (package and app) and `test/golden/fixtures/replay_vectors.json` pin today's wire and stored bytes
and the order and size of every random draw (`test/golden/README.md`). Do not edit them in passing and never
re-record to turn a red test green. The replay vectors cannot be regenerated any more, by design: a red replay is
a regression.

## Registry

`crypto-registry/crypto-registry.json` is generated by redpandaj and vendored here, pinned in
`crypto-registry/UPSTREAM.lock`; never edit it by hand.

- The Dart rows in `lib/src/crypto/suite/standard_suites.dart` are the subset Dart implements and the values it
  uses. Any other row, limit or lifetime is listed with its full content as "not implemented in Dart yet" in
  `test/crypto_core/registry_mirror_test.dart`, which fails on any divergence, row order included.
- Change order: redpandaj first, then `tool/sync_crypto_registry.sh --ref main` (repository root; it pins the
  commit that last changed the file), then the Dart rows.
- `tool/sync_crypto_registry.sh --check` verifies the lock hash, that the file equals the one at the pinned commit,
  that the pin is on redpandaj `main` (the only branch on the script's `ALLOWED_BRANCHES`; changing that list is a
  reviewed change; the lock's branch must be a plain name, no object id, `HEAD` or revision expression), that the
  file equals the registry at the tip of `main` and that the pin is the commit which last changed it there. So a registry change merged there
  turns CI here red until it is synced. When no source can tell, pre-push prints a notice and CI
  (`--require-pin-source`) fails; a tip known to differ fails in both.
- The pin must be on GitHub and stay on redpandaj `main` after the merge (merge commit, no squash).
