# 📂 packages/redpanda_light_client/lib/src/crypto/

> Kanal-, Gruppen- und OH-Kryptografie (Ed25519/X25519/HKDF/AES-256-GCM), Ratchet und T44-Rendezvous.

## Krypto-Kern (MS-CA Etappe 1)

Die kryptografischen Primitive laufen über die Ports: Protokoll-Code holt sie aus `crypto_root.dart`
(`crypto.link`, `crypto.onion`, `crypto.e2e`, `crypto.signatures`, `crypto.random`, `crypto.digest`).
Eine Sammelklasse für Primitive (`CryptoUtils`) gibt es nicht mehr.
Nicht über die Ports: direkte `dart:math`-Züge des Clients (Nonces signierter
Mailbox-Anfragen, Id einer neuen Mailbox, einige Message-Ids), von `rendezvous_timing.dart`
(Default `Random.secure()`), `hop_selector.dart` (nicht-sicheres `Random()` für die Hop-Wahl) und
`field_diagnostics.dart` (App), von der Import-Regel je Datei gezählt, und einzelne Längen-Literale
(`hop_selector.dart`, `oh_descriptor.dart`, `group_control.dart`, Channel-Secret, Participant-Id). Die Größen des Channel-Formats v4 sind Konstanten von `ChannelRendezvous`.

* 📁 **api/** — Ports (`DiffieHellman`, `Signer`, `Verifier`, `Aead`, `Kdf`, `Kem`, `RandomSource`, `Digest`, `CryptoProvider`) und Werttypen (`AlgId`, `SuiteId`, `Layer`, `PublicKey`, `PrivateKey`, `CryptoKeyPair`); importiert nur das Dart-SDK.

* 📁 **provider/** — Adapter über `package:cryptography`/`package:crypto` (X25519, Ed25519, AES-256-GCM, HKDF-SHA-256, SHA-256, `Random.secure()`); einziger Ort mit Krypto-Paketen, nur von `crypto_root.dart` importiert.

* 📁 **suite/** — `LinkSuite`/`OnionSuite`/`E2eSuite`, `SignatureScheme`, `StandardSuites` (Registerspiegel), `SuiteRegistry`; importiert nur `api/` (und `package:meta` für `@visibleForTesting`).

* 📄 **crypto_root.dart** — Kompositionswurzel: `crypto` (`CryptoRoot`: heutige Suite je Schicht, Signatur, Zufall, Digest, Registry) und Test-Override. Die Import-Regel (Krypto-Pakete und Provider-Namen nur in `provider/`, kein Export eines Krypto-Pakets, auch nicht dort, Direktiven-Ziele im Repo nur `*.dart` in den gescannten Verzeichnissen, Schichtung, kein Export des Providers, öffentliche Namen der Wurzel, `show`-Listen von Barrel und `crypto_testing.dart`, Export von `api/`, `suite/` und Wurzel nur durch diese beiden und innerhalb `api/`/`suite/`, Test-Einstiege, `Random`-Konstruktionen je Datei) prüft `packages/redpanda_light_client/test/crypto_core/crypto_import_rule_test.dart`.

## Dateien

* 📄 **channel_message.dart** — `ChannelMessage`: innerer Klartext eines Message-Format-v2-Payloads (proto3-kompatibler Codec).

* 📄 **channel_rendezvous.dart** — `ChannelRendezvous`, `RendezvousEntry`, `SignedRendezvousRecord`: T44-Channel-Rendezvous-DHT-Primitive (Gegenstück zu `ChannelDht` im Backend).

* 📄 **group_control.dart** — `GroupControl`, `KeyRotation`, `GroupInfoUpdate`, `GroupHandshake`: proto3-kompatible Codecs der MS08-Control-Plane.

* 📄 **group_crypto.dart** — `GroupCryptoSession`: Epochen, Chains, Gruppen-Envelopes v5/v6 (MS08).

* 📄 **message_crypto_v3.dart** — `MessageCryptoV3`: Kanal-Envelope v3 (MS03, AES-256-GCM, AAD = Channel-ID).

* 📄 **message_crypto_v4.dart** — `MessageCryptoV4`, `RatchetHeader`: Kanal-Envelope v4 mit Double Ratchet (MS03b).

* 📄 **oh_keypair.dart** — `OHKeypair`: Ed25519-Keypair zum Signieren von OH-Register/Fetch/Ack (MS03).

* 📄 **ratchet.dart** — `RatchetSession`, `RatchetStateUpdate`: Double-Ratchet-Zustand je Kanal (MS03b).
* 📄 **pairing.dart** — `PairingState`, `PairingMessage`, `PairingResult`: Wortvergleich nach dem Koppeln (commit, Zahl, Zahl) über dem Ratchet, rein und ohne I/O; die Bindung an den ersten Ratchet-Schritt steht in `ratchet.dart` (`toStored`/`bindingOf`).
* 📄 **pairing_words.dart** — `pairingWords`: die 2048 englischen BIP-39-Wörter (MIT-Lizenz), fest.

* 📄 **picture_pieces.dart** — `PicturePieces`: Stücke eines Bildes versiegeln, öffnen und zusammensetzen (Postfach-Eintrag v7, AES-256-GCM je Bildschlüssel).

* 📄 **rendezvous_manager.dart** — `RendezvousManager`: T44-Rendezvous-Zustand und Record-Builder (Publish/Refresh/Recovery).
