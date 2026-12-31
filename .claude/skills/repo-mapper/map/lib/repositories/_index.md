# 📂 lib/repositories/

> Datenzugriffsschicht (Repository-Pattern) für Domain-Objekte.

## Dateien

* 📄 **channel_repository.dart** — Channel-Repository (`ChannelRepository`
  Interface + `DriftChannelRepository` Implementierung). Mappt Domain-`Channel`
  zu/von Drift-Modellen, konvertiert Encryption-Keys zu/von Hex.
  Bietet `getChannels()`, `addChannel()`, `watchChannels()`.
  Exponiert `channelRepositoryProvider` und `channelsProvider` (StreamProvider).

* 📄 **group_repository.dart** — `GroupRepository`: Gruppen, Mitglieder, gepufferte Items (MS08).

* 📄 **message_repository.dart** — `MessageRepository`: Nachrichten, Pending-Queries, Retry-Buchhaltung.

* 📄 **outbound_handle_repository.dart** — `OutboundHandleRepository`: eigene OH-Registrierungen je Kanal.
* 📄 **sign_repository.dart** — `SignRepository`, `SignMemory`, `ReadState`: `contact_signs` und `messages.read_state`.
* 📄 **chat_light_repository.dart** — `chatLightsProvider`: Palette des Lichts je Chat, eine Abfrage für alle.
* 📄 **reaction_repository.dart** — `ReactionRepository`: `reactions`, die neueste Reaktion je Person und Nachricht.
