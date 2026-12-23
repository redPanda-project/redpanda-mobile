# 📂 packages/redpanda_light_client/

> Eigenständiges Dart-Paket: P2P-Netzwerk-Client mit Kademlia-DHT, TCP-Verbindungen,
> X25519/Ed25519 + AES-256-GCM-Verschlüsselung und Protobuf-Protokoll.

## Unterordner

* 📁 **[lib/](lib/_index.md)** — Quellcode: Client, Domain-Modelle, Netzwerk, Krypto.

## Wichtige Dateien

* 📄 **pubspec.yaml** — Paket `redpanda_light_client`. Dependencies: `protobuf`,
  `pointycastle`, `asn1lib`.
* 📄 **protos/commands.proto** — aus redpandaj vendorte Protobuf-Definitionen:
  Kademlia-Messages (Get/Store/Answer), Peer-Listen, Ping/Pong, Flaschenpost.
* 📄 **protos/crypto.proto** — aus redpandaj vendort: Schlüsselbündel und Krypto-Policy
  für Protokoll 24 (KeyBundle, SignedKeyBundle, CryptoPolicy, SignedPolicy); in Dart noch nicht benutzt.
* 📄 **protos/outbound.proto** — aus redpandaj vendort: OH-Register/Fetch/Ack/
  Revoke/Subscribe/Notify, MailItem, RoutingAck, OhNodeRecord, Status.
* 📄 **protos/UPSTREAM.lock** — gepinnter redpandaj-Commit + sha256 je Proto.
  Sync/Codegen: `tool/sync_protos.sh`, `tool/generate_protos.sh` (Repo-Root).
* 📄 **crypto-registry/crypto-registry.json** — aus redpandaj vendortes Krypto-Register
  (Algorithmen, Suites, Signatursätze; erzeugt aus `StandardSuites` in Java). Nie von Hand
  ändern; `tool/sync_crypto_registry.sh`. Spiegel-Test: `test/crypto_core/registry_mirror_test.dart`.
* 📄 **crypto-registry/UPSTREAM.lock** — gepinnter redpandaj-Ref/-Commit + sha256 des Registers.
  `--check` vergleicht Hash und Inhalt am gepinnten Commit (lokales Git-Dir oder
  raw.githubusercontent.com; CI strikt mit `--require-pin-source`); Tests des Skripts:
  `tool/test_sync_crypto_registry.sh` (offline, braucht jq oder python3). Der Pin muss ein
  Commit auf redpandaj `main` sein (einziger erlaubter Branch), und zwar der, der das Register
  dort zuletzt geändert hat; die Datei muss der Spitze von `main` gleichen (Änderung in Java
  macht Mobile-CI rot bis zum Re-Sync mit `--ref main`).

## Tests

* 📁 **test/golden/** — Goldtests und Fixtures: frieren die heutigen Bytes aller Formate ein
  (Transport, Garlic, 1:1, Gruppen, Postfach-Auth, Kanal-Ableitungen) und bringen eine vom Prüfling
  unabhängige Referenz-Krypto mit (`test/golden/support/reference_crypto.dart`). Eingefroren: nicht
  nebenbei ändern, nie neu aufzeichnen, um einen roten Test grün zu machen (`test/golden/README.md`).
* 📁 **test/crypto_core/** — Krypto-Kern: Vertragstests je Port mit veröffentlichten Vektoren
  (`test/crypto_core/port_contracts_test.dart`), Import-Regel
  (`test/crypto_core/crypto_import_rule_test.dart`), Schichtentrennung
  (`test/crypto_core/layer_separation_test.dart`), Replay mit festem Zufall gegen
  `test/golden/fixtures/replay_vectors.json` (`test/crypto_core/replay_full_scenario_test.dart`),
  Test-Zufallsquellen (`test/crypto_core/support/test_random_sources.dart`).

Unit-Tests: Handshake, Backoff, Peer-Deduplication, Peer-Liste, Connection-Logik,
Encryption, Channel, Multi-Peer.
E2E-Tests: Client-Connect, Ping-Pong, Launcher.
