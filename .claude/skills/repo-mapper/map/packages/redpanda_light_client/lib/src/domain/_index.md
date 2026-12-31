# 📂 packages/redpanda_light_client/lib/src/domain/

> Domain-Objekte des Light Clients: Channel, OH-Deskriptoren, ACKs, Gruppen und die
> typisierten `StateUpdate`-Events (T110).

## Dateien

* 📄 **channel.dart** — Repräsentiert einen sicheren Kommunikationskanal (`Channel`).
  Shared AES-256 Encryption- und Authentication-Keys. Serialisierbar zu/von JSON
  für QR-Code-Sharing. Channel-ID wird via SHA256-Hash der Keys berechnet.

* 📄 **channel_doctor_report.dart** — `ChannelDoctorReport`/`DoctorStage`/`DoctorStatus`: Ampel-Ergebnis des Verbindungs-Doctors (T25).

* 📄 **counterpart_oh_update.dart** — `CounterpartOhUpdate`: authentifizierte In-Band-Ankündigung neuer Gegenüber-OHs (T21/T42).

* 📄 **decrypted_message.dart** — `DecryptedMessage`: aus einer OH-Mailbox geholte, entschlüsselte Nachricht.

* 📄 **garlic_session_update.dart** — `GarlicSessionUpdate`: Reverse-Garlic-Session-Snapshot eines Kanals (MS05).

* 📄 **group_state.dart** — `GroupMemberInfo`, `GroupRegistration`, `GroupStateUpdate`, `GroupHandshakeEvent` (MS08).

* 📄 **loopback_result.dart** — `LoopbackResult`: Ergebnis des Loopback-Selbsttests (T20).

* 📄 **message_body.dart** — `MessageBody`: was eine Chat-Nachricht sagt: Text, Bildverweis, Zitat oder Reaktion.

* 📄 **reaction.dart** — `Reaction`, `ReactionKind`: Reaktion auf eine Nachricht und ihr Codec; die App speichert den Index.

* 📄 **oh_descriptor.dart** — `OHDescriptor`: Endpoint + oh_id + Public Key eines Outbound Handles.

* 📄 **oh_fetch_status.dart** — `OhFetchStatus`: Ergebnis eines Mailbox-Fetch-Versuchs.
* 📄 **plain_reason.dart** — `plainReason`: Fehlergründe des Clients in Worten für die Oberfläche.

* 📄 **oh_mailbox_update.dart** — `OhMailboxUpdate`: Cursor-/Expiry-Änderung eines eigenen OHs.

* 📄 **oh_registration.dart** — `OHRegistration`: registrierter eigener Outbound Handle.
* 📄 **contact_name_update.dart** — `ContactNameUpdate`: der Name, den sich ein Einzelkontakt selbst gibt (roh, die App bereinigt ihn), vor der Nachricht oder Kopplungszahl, die ihn brachte.
* 📄 **pairing_received.dart** — `PairingReceived`: eingegangene Nachricht des Wortvergleichs (nach dem Ratchet-Stand desselben Abrufs).

* 📄 **picture_reference.dart** — `PictureReference`, `PictureReport`: strenge Codecs für Bildverweis und Rückmeldung des Empfängers, mit den Grenzen (`PictureLimits`).
* 📄 **picture_updates.dart** — `PicturePieceReceived`, `PictureReportReceived`, `MailboxDrained`: was der Abruf der App über Bilder und leere Postfächer meldet.

* 📄 **rendezvous_state_update.dart** — `RendezvousStateUpdate`: T44-Rendezvous-Merge-Zustand eines Kanals.

* 📄 **reverse_garlic_block.dart** — `ReverseGarlicBlock`: Reply-Pfad-Deskriptor (MS05) inkl. proto3-Codec.

* 📄 **routing_ack.dart** — `RoutingAck`, `RoutingAckUpdate`, `ChannelAckUpdate` (MS06).

* 📄 **send_exceptions.dart** — `DepositException`, `RateLimitException`, `UnknownCounterpartException` (MS02b), `PairingSendException`.

* 📄 **state_update.dart** — `StateUpdate`-Basistyp des einen State-Kanals (`stateUpdates`), dazu `NodeScoreUpdate`, `OwnOhSetUpdate`.
* 📄 **sign.dart** — `Sign`, `SignPresence`: Wert und Kodierung eines Zeichens, strikte Grenzen, immer gleich lang.
* 📄 **sign_received.dart** — `SignReceived`: ein abgeholtes Zeichen eines Kontakts.
