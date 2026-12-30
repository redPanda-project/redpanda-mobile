// What a client with an app behind it may do before the app says "stored":
// nothing which tells anybody that it has received something.

import 'dart:math';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/decrypted_message.dart';
import 'package:redpanda_light_client/src/domain/oh_mailbox_update.dart';
import 'package:redpanda_light_client/src/domain/received_batch.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/wait_for.dart';
import 'v3_receive_test.dart';

Future<Rig> withApp({String? ratchetState, RatchetSession? partner}) async {
  final rig = await Rig.create(ratchetState: ratchetState, partner: partner);
  rig.client.awaitsStored = true;
  return rig;
}

List<ReceivedBatch> batches(Rig rig) =>
    rig.states.whereType<ReceivedBatch>().toList();

Future<ReceivedBatch> nextBatch(Rig rig, [int count = 1]) async {
  await waitFor(
    () => batches(rig).length >= count,
    description: '$count batches',
  );
  return batches(rig)[count - 1];
}

/// Lets everything run which does not wait for the app.
Future<void> settle() => pumpEventQueue(times: 200);

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  Future<(Rig, Future<List<DecryptedMessage>>, ReceivedBatch)> waiting() async {
    final rig = await withApp();
    rig.batches.add([rig.item(await rig.v4(chat(1, 'one')))]);
    final fetch = rig.client.fetchMessages(rig.ownOh);
    return (rig, fetch, await nextBatch(rig));
  }

  test('nothing is confirmed before the app answered', () async {
    final (rig, fetch, batch) = await waiting();
    var returned = false;
    fetch.then((_) => returned = true).ignore();
    final second = rig.client.fetchMessages(rig.ownOh);
    rig.client.confirmReceived('another');
    await settle();

    expect(batch.updates.whereType<DecryptedMessage>().single.content, 'one');
    expect(batch.updates.whereType<RatchetStateUpdate>(), hasLength(1));
    expect(batch.updates.whereType<OhMailboxUpdate>(), hasLength(1));
    expect(returned, isFalse);
    expect(rig.depositsToPartner, isEmpty);
    expect(rig.ackFetchRequests, isEmpty);
    expect(rig.fetchRequests, hasLength(1));

    rig.client.confirmReceived(batch.id);
    expect(await fetch, hasLength(1));
    await second;
    await waitFor(
      () =>
          rig.depositsToPartner.length == 1 && rig.ackFetchRequests.length == 1,
    );
    expect(await rig.ackedIds(), [HEX.encode(id(1))]);
  });

  test('a message left out is not acknowledged to the partner', () async {
    final (rig, fetch, batch) = await waiting();
    rig.client.confirmReceived(batch.id, notStored: {HEX.encode(id(1))});
    await fetch;
    await waitFor(() => rig.ackFetchRequests.length == 1);
    await settle();
    expect(rig.depositsToPartner, isEmpty);
  });

  test('not stored: the chat rests, nothing is confirmed', () async {
    final (rig, fetch, batch) = await waiting();
    rig.client.confirmReceived(batch.id, stored: false);
    expect(await fetch, isEmpty);
    expect(rig.ownOh.lastCursor, 0);
    expect(await rig.client.fetchMessages(rig.ownOh), isEmpty);
    await expectLater(
      rig.client.sendMessage(channelId, 'no'),
      throwsA(isA<DepositException>()),
    );
    await settle();
    expect(rig.fetchRequests, hasLength(1));
    expect(rig.ackFetchRequests, isEmpty);
    expect(rig.depositsToPartner, isEmpty);
  });

  test('a send waits for what was received to be stored', () async {
    final (rig, fetch, batch) = await waiting();
    var sent = false;
    final send = rig.client
        .sendMessage(channelId, 'back')
        .then((_) => sent = true);
    await settle();
    expect(sent, isFalse);
    expect(rig.depositsToPartner, isEmpty);

    rig.client.confirmReceived(batch.id);
    await fetch;
    await send;
  });

  test('killed before the write: both can read each other after', () async {
    final (rig, fetch, _) = await waiting();
    final send = rig.client.sendMessage(channelId, 'lost with the process');
    send.ignore();
    await settle();
    final partner = rig.partner;
    final held = rig.depositsToPartner.length;
    await rig.client.disconnect();
    await fetch;
    expect(held, 0);

    final again = await withApp(partner: partner);
    again.batches.add([again.item(await again.v4(chat(1, 'one')))]);
    final refetch = again.client.fetchMessages(again.ownOh);
    again.client.confirmReceived((await nextBatch(again)).id);
    expect(await refetch, hasLength(1));
    await again.client.sendMessage(channelId, 'back');
    await waitFor(() => again.depositsToPartner.length >= 2);
    for (final payload in List.of(again.depositsToPartner)) {
      await partner.decrypt(payload, channelId);
    }
  });

  for (final (name, end) in <(String, Future<void> Function(Rig))>[
    ('removing the chat', (rig) => rig.client.removeChannel(channelId)),
    ('disconnecting', (rig) => rig.client.disconnect()),
  ]) {
    test('$name ends the wait and confirms nothing', () async {
      final (rig, fetch, batch) = await waiting();
      await end(rig);
      await fetch;
      rig.client.confirmReceived(batch.id);
      await settle();
      expect(rig.ackFetchRequests, isEmpty);
      expect(rig.depositsToPartner, isEmpty);
    });
  }

  // The app as a few values: what is committed survives a kill. Every run
  // interrupts somewhere else.
  test('interrupted anywhere, every message arrives exactly once', () async {
    for (var seed = 0; seed < 25; seed++) {
      await _run(seed);
    }
  });
}

Future<void> _run(int seed) async {
  final random = Random(seed);
  String? ratchet;
  var cursor = 0;
  final rows = <String>[];
  final mailbox = <(int, MailItem)>[];
  var sequence = 0;
  var rig = await withApp();
  final partner = rig.partner;
  var readDeposits = 0;

  Future<void> check() async {
    for (; readDeposits < rig.depositsToPartner.length; readDeposits++) {
      final message = await partner.decrypt(
        rig.depositsToPartner[readDeposits],
        channelId,
      );
      if (!message.isChannelAck) continue;
      final acked = HEX.encode(message.ackMessageId!);
      expect(rows, contains(acked), reason: 'seed $seed: delivered, no row');
    }
  }

  void serve() {
    final other = rig.socket.onCommandFrame!;
    rig.socket.onCommandFrame = (command, payload) {
      if (command == 152) {
        final from = FetchRequest.fromBuffer(payload).cursor.toInt();
        // now and then what was handed out before comes along, in any order
        final again = random.nextInt(4) == 0;
        final items = [
          for (final (number, item) in mailbox)
            if (again || number > from) item,
        ]..shuffle(random);
        rig.socket.replyCommand(
          153,
          (FetchResponse()
                ..status = Status.OK
                ..nextCursor = fixnum.Int64(sequence)
                ..items.addAll(items))
              .writeToBuffer(),
        );
      } else {
        if (command == 156) {
          final upTo = AckFetchRequest.fromBuffer(
            payload,
          ).ackedSequenceId.toInt();
          mailbox.removeWhere((entry) => entry.$1 <= upTo);
        }
        other(command, payload);
      }
    };
  }

  Future<void> restart() async {
    await check();
    await rig.client.disconnect();
    rig = await withApp(ratchetState: ratchet, partner: partner);
    rig.ownOh.lastCursor = cursor;
    readDeposits = 0;
    serve();
  }

  serve();
  var written = 0;
  for (var step = 0; step < 60; step++) {
    if (written < 4 && (random.nextBool() || mailbox.isEmpty)) {
      written++;
      mailbox.add((
        ++sequence,
        rig.item(await partner.encrypt(chat(written, 'm'), channelId)),
      ));
    }
    if (written == 4 && rows.length == 4) break;
    final seen = batches(rig).length;
    var over = false;
    final fetch = rig.client.fetchMessages(rig.ownOh);
    fetch.whenComplete(() => over = true).ignore();
    await waitFor(() => over || batches(rig).length > seen);
    if (batches(rig).length == seen) continue;
    final batch = batches(rig).last;
    // 0: killed before the write, 1: a write fails, 2: killed after it
    final fate = step < 40 ? random.nextInt(8) : 7;
    if (fate == 0) {
      await restart();
      continue;
    }
    if (fate == 1) {
      rig.client.confirmReceived(batch.id, stored: false);
      await restart();
      continue;
    }
    for (final update in batch.updates) {
      if (update is DecryptedMessage && !rows.contains(update.id)) {
        rows.add(update.id);
      }
      if (update is RatchetStateUpdate) ratchet = update.stateJson;
      if (update is OhMailboxUpdate) cursor = update.lastCursor;
    }
    if (fate == 2) {
      await restart();
      continue;
    }
    rig.client.confirmReceived(batch.id);
    await fetch;
    await settle();
    await check();
  }
  expect(rows.toSet(), hasLength(4), reason: 'seed $seed');
  await rig.client.disconnect();
}
