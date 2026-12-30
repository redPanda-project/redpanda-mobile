# 📂 lib/screens/chat/

> Chat-Funktionalität: Nachrichten senden/empfangen und Channel-Sharing per QR-Code.

## Dateien

* 📄 **chat_screen.dart** — Chat-Seite (`ChatScreen`): lädt Chat und Nachrichten,
  hält Entwurf und Gelesen-Merker, setzt die Teile darunter zusammen.

* 📄 **chat_header.dart** — Kopf mit Bild, Name, Zustand und Menü.
  Darunter im Einzelchat „Online" bzw. „Last online …", wenn kein Hinweis vorgeht.
  `chat_screen.dart` meldet `SignService`, ob der Chat oben liegt und was zu sehen ist
  (`MessageListState.seenIds`), und zeigt gelesene Nachrichten mit blauen Haken.

* 📄 **message_list.dart** — Nachrichtenliste; hält die Leseposition, wenn Neues
  eintrifft, und zeigt den Knopf „nach unten" mit der Zahl der neuen Nachrichten.

* 📄 **message_bubble.dart** — Eine Nachricht mit Uhrzeit, Häkchen und Wartetext.

* 📄 **chat_composer.dart** — Eingabefeld und Senden-Knopf.

* 📄 **delivery_sheet.dart** — Einzelheiten zur Zustellung einer Nachricht.

* 📄 **share_qr_dialog.dart** — Dialog-Widget (`ShareChannelDialog`, StatelessWidget)
  zum Anzeigen eines QR-Codes für Channel-Sharing. Zeigt QR-Code via `qr_flutter`
  und den rohen Channel-Code als selektierbaren Text.
