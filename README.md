<p align="center">
  <img src="docs/images/hero.png" alt="RedPanda: the messenger without a company in the middle. Two phones showing a private chat and a group chat." width="100%">
</p>

# RedPanda

**Chat with your friends without a company in the middle.** RedPanda is an open-source messenger that works
without a phone number, without an account and without a central server. Your messages travel encrypted through a
network of nodes that anyone can run, even on a Raspberry Pi.

> **Beta.** Chats and groups work today and are covered by end-to-end tests against real nodes. The protocol is
> still changing, so an update may ask you to reconnect your chats. For now you build the app yourself, see
> [Try it](#try-it). Nobody has audited the security yet: please do not rely on RedPanda where your safety depends on
> it.

## What it looks like

| Your chats | One to one | Groups, in the dark | Invite by QR code |
|:---:|:---:|:---:|:---:|
| <img src="docs/images/screen-chats.png" alt="List of chats with the newest message of each" width="200"> | <img src="docs/images/screen-chat.png" alt="Private chat with delivery ticks" width="200"> | <img src="docs/images/screen-group.png" alt="Group chat in dark mode" width="200"> | <img src="docs/images/screen-invite.png" alt="Your own QR code, ready for a new contact to scan" width="200"> |

<sub>Rendered from the real app with made-up chats.</sub>

## What you can do today

- **Add a friend by QR code.** One of you shows a code, the other scans it, and you are connected. You can then
  compare a few words to make sure nobody is in between. No address book, no sign-up.
- **Chat privately.** End-to-end encrypted, with fresh keys as the conversation goes on (Double Ratchet).
- **Chat in groups** of up to 20 people. When members change, the group gets new keys.
- **See what happened to a message.** One tick: it is in your friend's mailbox. Two ticks: it is on their phone. Blue ticks: they read it.
  The list of chats tells you when a message is still waiting or was not sent.
- **Write to someone who is offline.** Encrypted messages wait in a mailbox in the network.
- **Send photos** in one-to-one chats, made small (at most 50 KB) and without their location data.
- **Remove a contact**, together with your messages with them on your phone.
- **Find out what is wrong.** Every one-to-one chat has a status page and a connection doctor.

**Not there yet:** push notifications, photos in groups, voice messages, videos and files, using one identity on
several devices.

| Platform | State |
|---|---|
| Android | Main platform. Receives in the background; for that, Android shows a permanent notification. |
| iPhone | Works, but receives messages only while the app is open. |
| Linux | Runs, used for development and tests. |
| Windows, macOS | Project files exist, not tested regularly. |
| Web | Does not work: browsers cannot open the direct connections the app needs. |

## How a message travels

```mermaid
flowchart LR
  A["Your phone"] --> R1["Node"] --> R2["Node"] --> R3["Node"] --> M[("Mailbox<br>of your friend")] --> B["Your friend's phone"]
  B -. "two ticks" .-> A
```

Your phone wraps each message in several layers of encryption, like an onion, and normally sends it through three
randomly chosen nodes. Each one removes a layer and learns only the next stop. The last one puts the message into
your friend's mailbox, where it waits until their phone picks it up. No node on the way can read it.

## Try it

There is no ready-made download yet, so for now this takes some experience with developer tools. You need Git,
[Flutter](https://docs.flutter.dev/get-started/install) with the Android SDK (use the version named as
`flutter-version` in [`flutter_ci.yml`](.github/workflows/flutter_ci.yml)) and an Android phone with USB debugging
switched on. For an iPhone you need a Mac with Xcode.

```bash
git clone https://github.com/redPanda-project/redpanda-mobile.git
cd redpanda-mobile
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter run --release
```

Do the same on a second phone, tap "Show my code" on one and "Scan a code" on the other, and say hi. The app
connects to our public test network by itself.

Want to help carry the network? [Run a node](https://github.com/redPanda-project/redpandaj#run-a-node).

## Privacy, honestly

- **What is protected:** nodes cannot read your messages. Over three nodes, each of them normally learns only the next
  stop. The node you are connected to can also be one of the three, even the last, and then sees more.
- **What is not:** other nodes see more. The one you are connected to sees your IP address. The node that keeps your
  mailbox also sees when messages arrive, and the node that keeps your friend's mailbox can usually tell which mailbox
  is yours. Someone who can watch the whole network can work out who talks to whom.
- **The network is still small,** and most of its nodes are run by the project. Until many independent people run
  nodes, one operator may see several stops of the same message, and a message may take fewer stops, down to only the
  node you are connected to.
- **On your phone:** chats and their keys are stored without extra encryption, protected by the phone's own lock and
  encryption. On Android they stay out of backups, so a new phone starts with an empty app. On an iPhone they are still
  part of the iCloud backup.
- **The QR code is the key to the chat.** Whoever sees it can join, so show it in person and do not send it around.
- **Crash reports are your choice.** The app asks once and sends nothing without your yes. Reports go to Sentry and
  should not contain your chats. A separate diagnostics switch, off by default, sends connection details such as mailbox
  ids and addresses for troubleshooting.

The full picture, including known weaknesses, is in the
[threat model](https://github.com/redPanda-project/docs/blob/main/docs/threat_model.adoc).

## What comes next

- **Replaceable cryptography**, including methods meant to withstand quantum computers. Parts are already in the
  code, switched off.
- **Push notifications**, so that phones can sleep, without telling Google and Apple more than necessary.

The [milestones](https://github.com/redPanda-project/docs/blob/main/docs/milestones/00_status_overview.md) show the
details.

## Take part

Try it, break it and [tell us what happened](https://github.com/redPanda-project/redpanda-mobile/issues). Code is
welcome too: branch from `main` and open a pull request. [docs/development.md](docs/development.md) explains the
structure of the project, the tests and the CI.

| Repository | What it is |
|---|---|
| **redpanda-mobile** | This app |
| [redpandaj](https://github.com/redPanda-project/redpandaj) | The node that carries the network |
| [docs](https://github.com/redPanda-project/docs) | Architecture, protocol and milestones |

## License

[GNU General Public License v3.0](LICENSE)
