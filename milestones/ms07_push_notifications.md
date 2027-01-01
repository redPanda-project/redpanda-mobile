# Frontend MS07: Push Registration & Background Fetch

## Status: Missing

> **Hinweis (Stand 2027-01): Der Plan ist in Teilen überholt.** `RegisterOhRequest` hat kein Feld für einen
> Push-Token, und die nächsten Nummern sind anders belegt (`owner_signature`, `auth_keys`, `auth_signature`).
> `registerOutboundHandle({channelId})` und `fetchMessages(oh)` in `client_facade.dart` sehen anders aus als im
> ursprünglichen Plan. Heute holt der Netzwerk-Client im Hintergrund-Isolate selbst ab (Abfragen und Hinweise des
> Knotens), auf Android gehalten durch `lib/services/foreground_service.dart`; auf iOS nur bei offener App.

> **Backend-Abhängigkeit**: Blocked bis [Backend MS07](https://github.com/redPanda-project/docs/blob/main/docs/milestones/backend/ms07_push_notifications.md) Done.
> Benötigt: Push-Token-Verarbeitung bei OH-Registration, FCM/APNs Wake-Up Sending.

## Goal

Push-Token bei OH-Registration mitschicken. Auf Wake-Up Push reagieren: Background Fetch auslösen, Nachrichten holen, lokale Notification anzeigen. iOS und Android.

## Prerequisites

- Frontend MS01 Done — OH-Registration + fetchMessages()
- Backend MS07 Done — Push-Token-Verarbeitung + FCM/APNs Sender

## Current State

| Component | File | Status |
|-----------|------|--------|
| OH Registration | `redpanda_light_client.dart` | Done (aus MS01) — kein Push-Token |
| Background Fetch | — | Missing |
| Push Packages | `pubspec.yaml` | Nicht vorhanden |
| Local Notifications | — | Missing |

## Spec

### 1. Push-Token holen und mitschicken

Token beim Start holen, bei Wechsel die Postfächer neu registrieren, den Token nur verschlüsselt an den Knoten des
Postfachs geben. Die Felder dafür in `RegisterOhRequest` und die Client-Schnittstelle sind neu zu entwerfen.

### 2. Aufwachen und abholen

Ein Push weckt nur. Abholen, Entschlüsseln und Speichern müssen über den bestehenden Weg laufen (ein
Netzwerk-Client, `MessageSyncService`): ein zweiter Client, der selbst in die Datenbank schreibt, würde den
Ratchet-Zustand auseinanderlaufen lassen (`docs/never-copy-or-turn-back.md`). Für iOS, das stille Pushes drosselt,
braucht es zusätzlich einen periodischen Abruf.

### 3. Local Notifications

**Package: `flutter_local_notifications`**

```dart
class LocalNotificationService {
  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();

  Future<void> init() async {
    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosSettings = DarwinInitializationSettings();
    await _plugin.initialize(InitializationSettings(
      android: androidSettings, iOS: iosSettings,
    ));
  }

  Future<void> showNewMessageNotification(int count) async {
    await _plugin.show(
      0, 'Redpanda',
      '$count neue Nachricht${count > 1 ? "en" : ""}',
      NotificationDetails(
        android: AndroidNotificationDetails('messages', 'Messages'),
        iOS: DarwinNotificationDetails(),
      ),
    );
  }
}
```

### 4. Platform-spezifische Config

**Android:**
- `android/app/google-services.json` — Firebase Config
- `AndroidManifest.xml` — Push Permission

**iOS:**
- `ios/Runner/GoogleService-Info.plist` — Firebase Config
- `ios/Runner/Runner.entitlements` — Push Notification Entitlement
- Background Modes: `remote-notification`, `fetch`

## Mobile Changes

| File | Action |
|------|--------|
| `pubspec.yaml` | `firebase_core`, `firebase_messaging`, `flutter_local_notifications`, `workmanager` |
| **New**: `push/push_service.dart` | Token-Retrieval, Refresh-Listener |
| **New**: `push/local_notification_service.dart` | Lokale Notifications anzeigen |
| **New**: `push/background_fetch.dart` | iOS/Android Background Fetch Fallback |
| `packages/redpanda_light_client/lib/src/client/redpanda_light_client.dart` | Push-Token in `registerOutboundHandle()` |
| `main.dart` | Firebase init, Background-Handler registrieren |
| `providers.dart` | `pushServiceProvider`, `localNotificationProvider` |
| `android/app/google-services.json` | Firebase Config (NEW) |
| `ios/Runner/GoogleService-Info.plist` | Firebase Config (NEW) |

## Acceptance Criteria

- [ ] Push-Token wird bei OH-Registration verschlüsselt an den Server geschickt
- [ ] App im Background: Wake-Up Push → Background Fetch → Nachrichten in DB → lokale Notification
- [ ] App im Foreground: Wake-Up Push → sofortiger Fetch (keine lokale Notification)
- [ ] Push-Payload enthält keinen Message-Content (nur `{"wake": "1"}`)
- [ ] Token-Refresh → automatische Re-Registration bei allen OHs
- [ ] iOS: Background Fetch Fallback (WorkManager, alle 15 Min)
- [ ] Android: Wake-Up Push funktioniert auch bei App-Kill
- [ ] Lokale Notification zeigt nur Anzahl ("3 neue Nachrichten"), keinen Content
- [ ] Notifications deaktiviert → kein Crash, Nachrichten beim nächsten Foreground-Open verfügbar

## Open Questions

1. Firebase erfordert Google-Konto — akzeptabel für eine Privacy-App?
2. UnifiedPush als Alternative für de-Googled Android?
3. Soll die lokale Notification den Sender-Namen zeigen? Erfordert Decryption im Background.
4. Wie mit iOS-Throttling umgehen — ist WorkManager (15 Min) ausreichend?
