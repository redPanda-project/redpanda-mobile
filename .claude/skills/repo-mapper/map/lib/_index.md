# 📂 lib/

> Flutter-App-Code: Screens, Datenbank, Repositories, Services und Shared-Komponenten.
> State-Management via Riverpod, Navigation via GoRouter, Persistenz via Drift.

## Unterordner

* 📁 **[domain/](domain/_index.md)** — App-Domänenregeln (Nachrichtenrichtung, Status-Lebenszyklus).
* 📁 **[database/](database/_index.md)** — Drift-ORM-Schema (Users, Channels, Messages, Peers).
* 📁 **[repositories/](repositories/_index.md)** — Repository-Pattern für Channels, Messages, Gruppen, eigene OHs.
* 📁 **[screens/](screens/_index.md)** — Alle App-Screens (Home, Chat, Channels, Onboarding, Debug).
* 📁 **[services/](services/_index.md)** — Outbox (Send-/Retry-Pfad), Persistenz-Kanal, Gruppen, Foreground-Service, Peer-Repository.
* 📁 **[shared/](shared/_index.md)** — Provider-Registry und wiederverwendbare Widgets.

## Dateien

* 📄 **main.dart** — App-Einstiegspunkt. Erstellt `MyApp` mit `ProviderScope`,
  verbindet RedPandaClient beim Start, verwaltet App-Lifecycle (Pause/Resume).
  Farben und Theme: `buildAppTheme` in `shared/app_theme.dart`.

* 📄 **router.dart** — GoRouter-Konfiguration, u. a. `/onboarding`, `/` (Home),
  `/chat/:conversationId`, `/settings`, `/network`, `/channels/…`, `/groups/…`.
  Redirect-Logik: erzwingt Onboarding falls kein User existiert.
