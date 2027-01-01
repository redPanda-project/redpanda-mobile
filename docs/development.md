# Development

## Structure

| Path | What it is |
|---|---|
| `lib/` | The Flutter app: `screens/`, `services/`, `repositories/`, `database/` (Drift), `shared/`, `domain/` |
| `packages/redpanda_light_client/` | Network, protocol and cryptography as a separate Dart package ([README](../packages/redpanda_light_client/README.md)) |
| `test/` | Unit and widget tests of the app |
| `integration_test/` | Two app instances talking to each other; the header of each file says how to run it |
| `tool/` | Scripts for tests, code generation and the pictures of the README |

The app uses Riverpod for state, GoRouter for navigation and Drift (SQLite) for storage. The network runs in its own
isolate, so the interface stays responsive. The cryptography is Ed25519, X25519, AES-256-GCM and HKDF-SHA-256, using
the `cryptography` package.

[Life of a message](life-of-a-message.md) follows a message through the code;
[what must never be copied or turned back](never-copy-or-turn-back.md) is about the key state in the database.

The message formats belong to [redpandaj](https://github.com/redPanda-project/redpandaj). The copies in
`packages/redpanda_light_client/protos/` and the generated code are never edited by hand.

## Set-up

Use exactly the Flutter version named as `flutter-version` in
[`flutter_ci.yml`](../.github/workflows/flutter_ci.yml): the formatter changes its output between releases, and
another version fails the CI.

```bash
flutter pub get
(cd packages/redpanda_light_client && flutter pub get)
dart run build_runner build --delete-conflicting-outputs   # database code
flutter run
```

Java 21 or newer is needed only for tests against a local node, `protoc` only for changes to the message formats.

## Tests

```bash
tool/t some_test            # a few tests, fast; --changed picks those of your changes
tool/pre_push_validation.sh # format, analysis and all unit tests; run it before every push
```

`tool/pre_push_validation.sh --with-e2e` also runs the end-to-end tests of the light client against a local node.
It needs Java 21 or newer and the node's jar:

```bash
gh release download latest --repo redPanda-project/redpandaj --pattern redpanda.jar --dir references/redPandaj/target
```

The emulator tests with two phones are described in
[`tool/emu_duo_e2e/README.md`](../tool/emu_duo_e2e/README.md).

To run the end-to-end tests with protocol 24, the nodes and clients need a test root for the crypto policy. The jar
has to know the switch and the mailbox and DHT formats of protocol 24. In `packages/redpanda_light_client`:

```bash
RP_PROTOCOL24=true RP_TEST_ROOT=test/crypto_core/vectors/redpandaj/policy-root-testnet.json \
  flutter test test/e2e --tags e2e --concurrency=1
```

## Conversation lab

Two light clients talk over a local network of nodes, and a JSON report says how long it took. It needs Java and the
node's jar (above), with protocol 24 a jar that knows the switch and the mailbox and DHT formats. Run it in `packages/redpanda_light_client`:

```bash
RP_LAB=1 RP_LAB_REPORT=/tmp/lab.json flutter test test/lab/conversation_lab_test.dart --tags lab
RP_LAB=1 RP_PROTOCOL24=true RP_TEST_ROOT=test/crypto_core/vectors/redpandaj/policy-root-testnet.json ...  # protocol 24
RP_LAB=1 RP_PROTOCOL24=true RP_LAB_ONION_SUITE=O-C1 ...      # prefer O-C1 (or O-C2) by a test policy
```

`test/e2e/protocol24_delivery_test.dart` runs on five nodes (ports 20280 to 20284, probe 20285) with the other onion
suite forbidden. It runs nightly and on demand, not on pull requests.

`RP_LAB_ONION_SUITE` signs a policy with the public test keys and cannot be combined with `RP_TEST_ROOT`.
`onionSuites` in the report is the suite each client's hop selection takes. `RP_LAB_NODES` (default 5),
`RP_LAB_WARM_ROUNDS` (default 2) and `RP_LAB_CLIENT_LOG` (a file for the clients' debug log) work with and without the
switch; `RP_LAB_NET=testnet` runs against the public testnet, without the switch only.

## CI

[`flutter_ci.yml`](../.github/workflows/flutter_ci.yml) runs on pull requests, on pushes to `main`, nightly and on
demand. The job `build` is green only if all three parts are:

- **`package`**: format, analysis and unit tests of the light client.
- **`app`**: format, code generation, analysis and tests of the app.
- **`e2e`**: the light client against the latest node. Pull requests and pushes run a short selection, nightly and
  manual runs (`gh workflow run flutter_ci.yml --ref <branch>`) all of them.

## Pictures of the README

`tool/readme_screenshots/render.sh` renders them from the real app with made-up chats. It needs Flutter and Chrome,
but no phone and no network. Run it again after visible changes to the app.
