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
   Each further copy of a text or photo asks for a receipt too, into another own mailbox. Such a side receipt only
   reports "stored"; only the first copy blames hops and re-sends, and only while no copy is stored. If the first copy
   finds its mailbox expired and another is stored, the worker repeats the lookup of the contact (`LostMailboxSearch`,
   memory only). A `routed` message stored only in mailboxes the contact no longer names is queued again, counted
   towards the resend bound.

## Receiving

1. Worker: a poll or a node's notice leads to `fetchMessages` → `_processItem` per item: decrypt, then a
   `DecryptedMessage`.
2. What one fetch changed in a chat travels as one `ReceivedBatch`.
3. App: `MessageSyncService._persistBatch` writes it in one transaction (`_storeMessage` →
   `insertIncomingIfNew`, which drops a second copy by message id).
4. Only then `confirmReceived`. The worker now sends the Channel-ACK to the sender (`_sendChannelAck`) and
   acknowledges the fetch to the node, which deletes the items (`_finishFetch`). If the database cannot be written,
   nothing is confirmed and the node hands the items out again.
5. The sender fetches the Channel-ACK the same way: `ChannelAckUpdate` → `OutboxService.onChannelAck` →
   `delivered`, **two ticks**.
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

Reactions take the same way: a hidden row in `messages` carries an own one. Pictures add pieces which do not move
the ratchet (`PictureService`, `milestones/ms10_pictures.md`).
