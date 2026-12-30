# 📂 lib/screens/home/

> Hauptbildschirm der App mit Channel-Liste und Navigation.

## Dateien

* 📄 **home_screen.dart** — Haupt-Hub (`HomeScreen`, ConsumerWidget).
  Zeigt Channel-Liste via `contactsProvider` als ListView mit Avataren.
  Kopf `HomeHeader`, Plus-Knopf `NewChatButton`; ohne Chats `FirstContact`.
  Navigiert zu `/chat/:uuid`, `/channels/join`, `/channels/create`.
