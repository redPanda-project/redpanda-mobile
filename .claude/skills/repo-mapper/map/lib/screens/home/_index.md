# 📂 lib/screens/home/

> Hauptbildschirm der App mit Channel-Liste und Navigation.

## Dateien

* 📄 **home_screen.dart** — Haupt-Hub (`HomeScreen`, ConsumerWidget).
  Zeigt Channel-Liste via `contactsProvider` als Slivers mit Avataren.
  Leiste `HomeBar` mit Plus `NewChatButton`, großer Titel `HomeTitle` mit Verbindungszustand; ohne Chats `FirstContact`.
  Navigiert zu `/chat/:uuid`, `/channels/join`, `/channels/create`.
