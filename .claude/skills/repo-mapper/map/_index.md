# RedPanda Mobile: map

A Flutter messenger (Riverpod, GoRouter, Drift) on a network client in its own Dart package, which runs in a
background isolate.

## App (`lib/`)

| Folder | What is in it |
|---|---|
| `database/` | Drift schema and migrations |
| `repositories/` | reads and writes of the database, one subject each |
| `services/` | what acts on its own: outbox, persistence of what the network reports, groups, pictures, signs, pairing, logging |
| `domain/` | small rules without I/O |
| `screens/` | one folder per subject: chat, home, contact, pairing, group, channels (status, doctor), network, settings, onboarding |
| `shared/` | providers, theme, widgets used by several screens |

`main.dart` starts the app and the services, `router.dart` has the routes.

## Network client (`packages/redpanda_light_client/`)

| Folder | What is in it |
|---|---|
| `lib/src/client/` | the client itself, the facade's isolate proxy and the commands between the two |
| `lib/src/crypto/` | cryptography, channel and group protocols; see `README.md` there |
| `lib/src/domain/` | message contents and the events the app receives (`StateUpdate`) |
| `lib/src/network/` | connections to nodes; `lib/src/network/v24/` is protocol 24 (off by default) |
| `lib/src/garlic/` | routes over several nodes, reply paths, node scores |
| `protos/` | wire formats; `client/` is owned here, the rest comes from redpandaj |
| `crypto-registry/` | vendored from redpandaj |
| `test/` | unit tests, `test/golden/` (frozen bytes), `test/e2e/` (against real nodes), `test/lab/` (timing) |

The other folders of `lib/src/` are small helpers; `lib/src/generated/` is generated.

## Elsewhere

`test/` (app), `integration_test/` (two phones), `tool/` (scripts, CI guards), `milestones/` (plans as written at
their time), `docs/`.

## Ways through the code

- A message: `docs/life-of-a-message.md`.
- Network to database: `client_facade.dart` (`stateUpdates`) → `lib/services/message_sync_service.dart`.
- App to network: `client_facade.dart` → `isolate_client.dart` → `isolate_protocol.dart` →
  `redpanda_light_client.dart`.
- Recipes for a message kind, table, setting or command: `CLAUDE.md`.
