# CLAUDE.md — Project Instructions

## Before Every Push

Run `tool/pre_push_validation.sh` (the **Pre-Push Validation** skill,
`.claude/skills/pre-push-validation/SKILL.md`) before every `report_progress` call.
It mirrors the CI pipeline step by step, except for the node-backed E2E suites,
and catches formatting, analysis, and unit-test failures before they reach
GitHub Actions. The E2E suites are not required before a push: CI runs a short
selection of them on every PR into `main`, and all of them nightly and on a
manual run (`gh workflow run flutter_ci.yml --ref <branch>`). **No PR is merged
before Flutter CI, including that selection, is green on its head commit**.
GitHub does not enforce this (`main` has no required checks), so check it before
merging. Run all suites locally
with `--with-e2e` (or start the manual run) for changes the selection does not
cover, e.g. while working on `test/e2e`, and always before a push that no PR run
covers. A pass is exit code 0 **and**
the last line `PRE_PUSH_VALIDATION_OK` — never reconstruct the steps as an
ad-hoc `cmd | tail && echo OK` chain, and never pipe the script itself into
`tail`: a pipe swallows the failing exit code (TD048). The script prints
both the CI pin and your local toolchain version and refuses to run when they
differ — see *Flutter / Dart Versions* below.

## Fast test loop (T252)

While iterating use `tool/t some_test [other_test#part of a name]`,
`tool/t --changed [ref]` (tests belonging to your changes plus the rule tests)
and `tool/t --compile` (analysis only). Little output, full log in `.t/test.log`,
`T_JOBS` sets the parallelism (default 2). `e2e` and `lab` tests never run here,
and formatting is not checked: the pre-push validation above stays the gate.

## Key Rules

- **dart format**: CI checks ALL files in `packages/redpanda_light_client/` and the
  project root — not just changed files. Always format entire directories.
- **flutter analyze**: Treats `info` level lint issues as errors (exit code 1).
- **Protobuf classes**: Every `GeneratedMessage` subclass needs `clone()` and
  `copyWith()` methods annotated with `@$core.Deprecated`.
- **Stale package config**: run `flutter pub get` inside
  `packages/redpanda_light_client` (not just at the root) after every pull —
  a stale package-local `.dart_tool/package_config.json` (old
  `languageVersion`) makes a healthy main show dozens of analyzer errors and
  "unformatted" files (TD083/TD088). The pre-push script does this before any
  analyze/format; do it yourself before an ad-hoc analyze or format.
- **build_runner**: App uses Drift ORM. Run `dart run build_runner build
  --delete-conflicting-outputs` before analyze to regenerate `database.g.dart`.
  If it crashes with `InvalidOutputException … not in the build` (stale
  incremental state after a file of the path dependency was deleted), remove
  `.dart_tool/build/asset_graph.json` and build again; the pre-push script
  does exactly that once, on any build_runner failure.

## Architecture guideline (not enforced)

New code under `lib/screens/**` should not import
`package:redpanda/database/**` or `package:drift`, and should not use
`dbProvider` directly. It should go through `lib/repositories/**` or
`lib/services/**`. Nothing checks this automatically: `import_lint` was
removed in #109 because its rules never ran, and `arch_test` was removed in
T138 because it had no call site and cannot fail a build. Two screens still
break the rule (`grep -rln "package:redpanda/database\|dbProvider\|package:drift" lib/screens`):
`onboarding_screen.dart` (user insert) and `chat_screen.dart` (user lookup,
the `messagesStreamProvider` stream and `channelProvider` future, and the
Drift row types in its UI). Move that code behind repositories only when you
touch it anyway (TD077/TD084).

## Crypto architecture (import rule enforced)

The cryptographic primitives of package and app sit behind ports, under
`packages/redpanda_light_client/lib/src/crypto/`:
`api/` (ports and value types, SDK imports only), `provider/` (the adapters
over `package:cryptography` / `package:crypto` / `package:pqcrypto`; the
`pqcrypto` version is pinned exactly and raised only after reading its diff;
its own randomness is never used, adapters draw from `RandomSource`), `suite/` (suites per layer,
registry mirror, limits, root profiles), `proto/` (strict codec of the
identity and policy messages of `crypto.proto`), `policy/` and `identity/`
(crypto policy and identity bundles) and `crypto_root.dart` (composition
root).

- **Rule (enforced)**: crypto packages and the names declared in `provider/`
  appear only under `provider/` — in the package (`lib/`, `bin/`, `tool/`) and
  in the app (`lib/`, `integration_test/`, `tool/`). Layering: `api/` imports
  only the SDK, `suite/` only `api/` and `package:meta`; `proto/`, `policy/`
  and `identity/` only `package:meta` and the layers below (`proto/`: `api/`;
  `policy/`: also `suite/`, `proto/`; `identity/`: also `policy/`). The
  protocol-24 link layer `src/network/v24/` imports only these directories
  but `provider/`, `package:meta`, its own files and the SDK without
  `dart:io`. Under
  `lib/`, only `src/generated/` imports the generated messages of
  `crypto.proto`: `proto/` is their one reader. Ids are not made from number
  literals in protocol code, and `algIdValue`/`suiteIdValue` stay in the
  crypto core. Only
  `crypto_root.dart` imports `provider/`; nobody exports it. A new dependency
  must be classified as crypto or non-crypto. The root's public names, the
  barrel's and `crypto_testing.dart`'s `show` lists, the testing-only entry
  points and every `Random()`/`Random.secure()` outside `provider/` are
  checked too. A library of these directories or `crypto_root.dart` may be
  exported only by the barrel (with `show` lists), `crypto_testing.dart`, and
  inside its own directory. Enforced by
  `packages/redpanda_light_client/test/crypto_core/crypto_import_rule_test.dart`:
  no exceptions list for imports and provider names; `Random()`/
  `Random.secure()` constructions outside `provider/` are capped per file by
  count (`directRandomUses`). It reads source text: directives and names, not
  resolved types.
- **Protocol code** imports `src/crypto/crypto_root.dart` (the app: the barrel,
  which shows only `crypto`, `CryptoRoot` and `AeadAuthenticationException`)
  and takes `crypto.link` / `crypto.onion` / `crypto.e2e`
  (`.dh`, `.aead`, `.kdf`), `crypto.signatures`, `crypto.random`,
  `crypto.digest`.
- **Not enforced**:
  - *Randomness the rule cannot see*: a `Random` passed in from elsewhere,
    `dart:ffi` or the platform, and crypto inside packages classified
    non-crypto (`uuid`). A local path package classified non-crypto is not
    scanned either (today the only path dependency is the light client,
    which is). The client (nonces of signed mailbox requests, some
    message ids), `client/rendezvous_timing.dart`
    (timer jitter, `Random.secure()` as the default of an injectable
    `Random`), `garlic/hop_selector.dart` (hop choice, a non-secure
    `Random()`) and `lib/services/field_diagnostics.dart` (boot id) still
    draw from `dart:math` directly, as before — pinned by count, not
    migrated. A generator behind another name
    (`typedef R = Random;`, a subclass) is not seen, and inside a listed file
    a `Random()` can be swapped for a `Random.secure()` without changing the
    count.
  - *Lengths from the ports.* A convention for the migrated call sites, not
    checked. Literals remain: the hop-key hex length in `hop_selector.dart`,
    the Ed25519 key length in `oh_descriptor.dart`, in `group_control.dart`
    the X25519 member-key and Ed25519 member/admin-id checks and the
    group-id checks, and the channel-secret and participant-id lengths. The sizes of channel format v4
    are constants of the format (`ChannelRendezvous`), not suite lengths;
    `test/crypto_core/channel_format_v4_suites_test.dart` fails if a suite no
    longer fits them.
- **Protocol 24 crypto state**: the signed policy and the verified key
  bundles live in the app's database (since schema 20, `stored_policies`,
  `key_bundles`), the judging in the network worker
  (`client/crypto_state.dart`). The worker asks for a write with
  `PolicyStoreRequest`; the policy takes effect only after
  `confirmPolicyPersisted` (`CmdPolicyPersisted`), and the app never writes
  over anything but what the request names in `replaces`. None of this exists
  unless `RedPandaClient.keepsCryptoState`.
- **Protocol 24 on the wire** (light client, off by default;
  `--dart-define=RP_PROTOCOL24=true`, tests `RP_PROTOCOL24`): with the switch
  on the client dials protocol 24 only (`network/v24/`, entered through
  `ActivePeer`), with it off protocol 23 only, and the protocol-23 path stays
  as it is. Gate: nothing is dialled before `cryptoReady` (tests and the lab
  restore a state, `test/helpers/memory_crypto_store.dart`), never without a
  root to trust, and no stored hop key is used. A failed handshake writes
  nothing about a node to the peer repository before the node has
  authenticated itself. Seed pins: `--dart-define=RP_SEED_PINS=ip:port=<64
  hex>,...` (`network/seed_pins.dart`), IPv4 only; with pins every seed needs
  one and host names are not dialled. A new crypto policy spreads over the
  standing connections (`network/v24/policy_exchange.dart`), and connections
  it no longer fits are replaced (`network/v24/link_renewal.dart`): one with a
  refused suite at once within its time limit, the others one at a time; the
  delays and counts are constants there. Connection set-up is timed with
  `packages/redpanda_light_client/tool/measure_handshake.dart`.
- **Frozen bytes**: `test/golden/**` (package and app) and
  `test/golden/fixtures/replay_vectors.json` pin today's wire and stored bytes
  and the order and size of every random draw. Do not edit them in passing and
  never re-record to turn a red test green (`test/golden/README.md`). The
  replay vectors cannot be regenerated any more (the generator patch targeted
  `CryptoUtils._random`), by design: a red replay is a regression, never a
  reason to re-record.
- **Crypto registry**: `packages/redpanda_light_client/crypto-registry/crypto-registry.json`
  is a vendored artefact generated by redpandaj (`tool/sync_crypto_registry.sh`,
  pinned in `crypto-registry/UPSTREAM.lock`) — never edit it by hand. The Dart
  rows in `lib/src/crypto/suite/standard_suites.dart` are the subset Dart
  implements, and the values (limits, lifetimes, sets, root profiles) it uses;
  any other registry row, limit or lifetime is listed with its full content as
  "not implemented in Dart yet" in
  `test/crypto_core/registry_mirror_test.dart`, which fails on any divergence
  (including row order) and on any row or value in neither place. Change
  the registry in redpandaj first, re-sync, then adapt the Dart rows.
  `tool/sync_crypto_registry.sh --check` verifies the lock hash and that the
  file equals the one at the redpandaj commit pinned in the lock (read from a
  local git dir holding the pin, or tokenless from raw.githubusercontent.com).
  It also verifies provenance: the pin is a commit on the redpandaj branch
  named in the lock (`upstream-branch`, always `main`; the sync's former
  `--branch` option is gone) — `git merge-base --is-ancestor` in a local git
  dir with that branch, else GitHub's compare API (`behind` or `identical`,
  merge base = the pin). The lock's branch name is not trusted: `--check`
  accepts only the names on `ALLOWED_BRANCHES` in the script (only `main`)
  and never an object-id-like name, `HEAD` or a revision expression; changing
  the allowlist is a reviewed change of the script. And freshness: the
  vendored file equals the registry at the tip of redpandaj `main`, and the
  pin is the commit that last changed it there (same policy as the vendored
  protos, `tool/sync_protos.sh --check --ref main`). So a registry change
  merged on redpandaj `main` turns mobile CI red until it is re-synced here —
  intended: change the registry in Java first, then re-sync with
  `tool/sync_crypto_registry.sh --ref main` (it pins the commit that last
  changed the file) and adapt the Dart rows. Pre-push prints a notice when no
  source can tell; CI (`--require-pin-source`, with the workflow's
  `github.token`) fails instead. A tip that is known to differ fails in both.
  The pin must be on GitHub and must stay on redpandaj `main` after the merge
  (merge commit, no squash).
- **Deterministic randomness in tests**:
  `overrideCryptoForTesting(CryptoRoot.standard(random: SeededRandomSource(seed)))`
  with `tearDown(resetCryptoForTesting)`, imported from
  `package:redpanda_light_client/crypto_testing.dart` (the barrel does not
  export them); `SeededRandomSource` and
  `RecordingRandomSource` are in the package's
  `test/crypto_core/support/test_random_sources.dart`.
  The override does not cross isolates.

## Validation Steps Summary

1. **Light Client** (`packages/redpanda_light_client`):
   `flutter pub get` → `dart format --output=none --set-exit-if-changed .` → `flutter analyze` → `flutter test --exclude-tags 'e2e || lab'` (E2E, `flutter test test/e2e --tags e2e --concurrency=1`: in CI a short selection on a PR, all nightly and on a manual run; locally optional via `--with-e2e`)

2. **Main App** (project root):
   `flutter pub get` → `dart format --output=none --set-exit-if-changed .` → `dart run build_runner build --delete-conflicting-outputs` → `flutter analyze` → `flutter test`

> No push is allowed without a successful run of these steps
> (`tool/pre_push_validation.sh` exits 0 and prints `PRE_PUSH_VALIDATION_OK`),
> and no merge without a green Flutter CI run, including its E2E selection, on the
> PR's head.
> On failure: fix the problem and re-run the validation.

## Flutter / Dart Versions

The source of truth is `flutter-version:` in
`.github/workflows/flutter_ci.yml`. Everything else must match it: the
`flutter-version:` in `emu_duo_e2e.yml` (the pre-push script refuses to run
when the two workflow pins differ, and CI checks the same via
`tool/pre_push_validation.sh --pins-only`), your local `~/tools/flutter`, and this
section. Read the version out of `flutter_ci.yml` — do not trust a version
repeated anywhere else, including here. At the time of writing it is
**Flutter 3.50.4 (Dart 3.14.4)**; if this line and `flutter_ci.yml` disagree,
`flutter_ci.yml` wins and this line is stale.

Run `dart format` with that exact version. The formatter changes its output
between Dart releases, so a mismatched local toolchain reformats unrelated files
and a floating CI toolchain turns PRs red without a code change (which is what
`'3.x'` did on 2026-08-30). Bumping the toolchain is a deliberate PR that
changes both workflow pins and this section together (and checks
`.claude/skills/pre-push-validation/SKILL.md`, which intentionally carries no
version literal), and carries any resulting repo-wide reformat.

Both manifests declare `environment.sdk: ^3.12.0`, but the resolved
dependencies raise `pubspec.lock`'s floor to `sdks.dart: >=3.13.0 <4.0.0`, so a
toolchain below Dart 3.13 cannot resolve this repo at all. That floor is a
lower bound, not the pin.

## Maintenance: Flutter pin

The exact pin cannot go stale loudly — Dependabot bumps action refs, not the
`flutter-version:` string — so check it periodically (part of the repo
maintenance routines, TD086):

1. Compare the pin in `flutter_ci.yml` with the latest stable:
   `curl -fsSL https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json | jq -r '.current_release.stable as $h | [.releases[] | select(.hash==$h and .channel=="stable")][0].version'`
   (not `gh api repos/flutter/flutter/releases/latest` — GitHub releases are
   not maintained for Flutter stable, that endpoint is years out of date).
2. If it lags (security patch or new stable), bump deliberately in **one** PR:
   both workflow pins, the version line above,
   `.claude/skills/pre-push-validation/SKILL.md` (check it; it intentionally
   carries no version literal), the local `~/tools/flutter`,
   and the resulting repo-wide `dart format` / `pubspec.lock` churn.
