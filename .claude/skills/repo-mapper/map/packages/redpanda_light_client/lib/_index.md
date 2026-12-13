# 📂 packages/redpanda_light_client/lib/

> Public API und interne Quellcode-Bibliothek des Light Clients.

## Unterordner

* 📁 **[src/](src/_index.md)** — Interne Implementierung (Client, Domain, Models, Network, Security).

## Dateien

* 📄 **redpanda_light_client.dart** — Library-Export der öffentlichen API.
* 📄 **crypto_testing.dart** — Nur für Tests (Paket und App): `overrideCryptoForTesting`, `resetCryptoForTesting`, `CryptoRoot`, `RandomSource`. Ausgelieferter Code darf die Datei nicht importieren (Import-Regel).
