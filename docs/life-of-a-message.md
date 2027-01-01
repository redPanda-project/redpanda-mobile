# Life of a message

From the send button to two ticks. "App" is the main isolate (`lib/`), "worker" the network isolate
(`RedPandaLightClient` in `packages/redpanda_light_client/`). The two talk through `RedPandaIsolateClient`.

## Sending, one to one

1. App: the chat screen calls `OutboxService.enqueue`. `MessageRepository.insertOutgoing` stores the row with a
   fresh message id and status `pending`, before the first try.
2. `OutboxService.runPass` takes the waiting rows and calls `RedPandaClient.sendMessage`. It is the only send path
   of chat messages and decides about every retry (`backoffFor`, resend bound).
3. Worker: `sendMessage` → `_sendToChannel` builds a `ChannelMessage` and encrypts it with the chat's
   `RatchetSession`. Not before everything received for this chat is stored (`ReceivedBatches.whenStored`). The new
   ratchet state goes to the app (`RatchetStateUpdate`).
4. The packet goes over the contact's reply path (`_sendViaRgb`) if one is pending, the message fits it and the
   forward path would not be the only one to get an R-ACK (`_routeFor`); else over garlic routes into each of their
   mailboxes (`_depositViaGarlicToAll`), each copy handed to another connected node (`chooseEntries`).
5. The app marks the row `sent`: handed to a node, no more.
   For a chat message the worker also reports the way of each copy (`MessageWaysUpdate`, then a
   `MessageWayResult` per receipt or timeout); the app keeps them 30 days (`message_ways`).
6. The mailbox node answers with an R-ACK: `_handleRoutingAck` → `RoutingAckUpdate` →
   `OutboxService.onRoutingAck` → `routed`, **one tick**. No or a bad answer re-queues the row. Not every send can
   ask for one.

## Receiving

1. Worker: a poll or a node's notice leads to `fetchMessages` → `_processItem` per item: decrypt, then a
   `DecryptedMessage`.
2. What one fetch changed in a chat travels as one `ReceivedBatch`.
3. App: `MessageSyncService._persistBatch` writes it in one transaction (`_storeMessage` →
   `insertIncomingIfNew`, which drops a second copy by message id).
4. Only then `confirmReceived`. The worker now sends the Channel-ACK to the sender (`_sendChannelAck`; in a 1:1
   chat it names the own mailbox the message was read from, if that one is announced to the contact) and
   acknowledges the fetch to the node, which deletes the items (`_finishFetch`). If the database cannot be written,
   nothing is confirmed and the node hands the items out again.
5. The sender fetches the Channel-ACK the same way: `ChannelAckUpdate` → `OutboxService.onChannelAck` →
   `delivered`, **two ticks**. From the first confirmation, `MessageWayRepository.confirmed` also notes on the ways
   where and when the contact says it picked the message up.
6. The screen follows the database (`MessageRepository.watchConversation`). Read receipts are a separate quiet
   signal (`SignService`) and colour the two ticks.

## Groups

The same, with these differences.

- `sendMessage` → `_sendToGroup`: one ciphertext under the own sender chain, sent to each member's mailbox
  (`_fanOutToGroup`, `_sendToGroupMember`). The app notes who is to get a message when it is queued.
- Confirmations are counted per member (`message_receipts`): one tick when every recipient's mailbox has it, two
  when every recipient confirmed (`_sendGroupAck`).
- Receiving: `_handleGroupItem`. An item of a key change which has not arrived is kept
  (`group_pending_items`) and read later (`_drainGroupBuffer`).
- A new member joins and keys change over the one-to-one chats and the group mailboxes; see `GroupService` and
  `GroupRepository`.

## What "Info" shows

- An own text or photo of a 1:1 chat with stored ways: a picture of them (`lib/screens/chat/way/`,
  `lib/domain/way_view.dart`). Of a photo only the mailboxes of its message and its number of pieces; the ways of
  the pieces are not kept.
- An own group message: the times, and for each member whether it is confirmed (`member_ways.dart`,
  `message_receipts`). The ways to members are not kept.
- A received message, and an own one without stored ways: the times. The way a message took to this phone is not
  stored.

Reactions take the same way: a hidden row in `messages` carries an own one. Pictures add pieces which do not move
the ratchet (`PictureService`, `milestones/ms10_pictures.md`).
