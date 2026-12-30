// What a client with an app behind it may do before the app says "stored":
// nothing which tells anybody that it has received something.

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'dart:math';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/oh_id.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/decrypted_message.dart';
import 'package:redpanda_light_client/src/domain/oh_mailbox_update.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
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

/// A mailbox of the chat whose id can be renewed.
Future<OHRegistration> derived(Rig rig) async => OHRegistration(
  ohId: OhId.derive(rig.ownOh.keypair.publicKeyBytes),
  keypair: rig.ownOh.keypair,
  expiresAtMs: rig.ownOh.expiresAtMs,
  channelId: rig.ownOh.channelId,
);

void renewed(Rig rig) => rig.socket.replyCommand(
  151,
  (RegisterOhResponse()..status = Status.OK).writeToBuffer(),
);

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

    expect(batch.updates.whereType<DecryptedMessage>().single.body.text, 'one');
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
      rig.client.sendMessage(channelId, const MessageBody(text: 'no')),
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
        .sendMessage(channelId, const MessageBody(text: 'back'))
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
    final send = rig.client.sendMessage(
      channelId,
      const MessageBody(text: 'lost with the process'),
    );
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
    await again.client.sendMessage(channelId, const MessageBody(text: 'back'));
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

  test('not stored while the next fetch is out: nothing moves', () async {
    final (rig, first, batch) = await waiting();
    final node = rig.socket.onCommandFrame!;
    void Function()? held;
    var hold = false;
    rig.socket.onCommandFrame = (command, payload) {
      if (command == 150) {
        renewed(rig);
      } else if (command == 152 && hold) {
        held = () => node(command, payload);
      } else {
        node(command, payload);
      }
    };
    // Collects behind the first batch and waits on its own.
    expect(await rig.client.renewOutboundHandle(await derived(rig)), isTrue);
    hold = true;
    rig.batches.add([rig.item(await rig.v4(chat(2, 'two')))]);
    rig.client.confirmReceived(batch.id);
    await first;
    final between = await nextBatch(rig, 2);
    final second = rig.client.fetchMessages(rig.ownOh);
    await waitFor(() => held != null && rig.ackFetchRequests.length == 1);
    final before = rig.states.length;
    final cursor = rig.ownOh.lastCursor;

    rig.client.confirmReceived(between.id, stored: false);
    held!();
    expect(await second, isEmpty);
    await settle();

    expect(rig.ackFetchRequests, hasLength(1));
    expect(rig.ownOh.lastCursor, cursor);
    expect(
      rig.states
          .skip(before)
          .where(
            (u) =>
                u is OhMailboxUpdate ||
                u is DecryptedMessage ||
                u is RatchetStateUpdate ||
                u is ReceivedBatch,
          ),
      isEmpty,
    );
  });

  for (final whileBlocked in [false, true]) {
    test('a mailbox made anew starts at 0, '
        '${whileBlocked ? 'blocked' : 'before "not stored"'}', () async {
      final rig = await withApp();
      final node = rig.socket.onCommandFrame!;
      rig.socket.onCommandFrame = (command, payload) =>
          command == 150 ? renewed(rig) : node(command, payload);
      final oh = await derived(rig);
      rig.batches.add([rig.item(await rig.v4(chat(1, 'one')))]);
      final first = rig.client.fetchMessages(oh);
      rig.client.confirmReceived((await nextBatch(rig)).id);
      await first;
      final stored = oh.lastCursor;
      expect(stored, isNot(0));
      rig.batches.add([rig.item(await rig.v4(chat(2, 'two')))]);
      rig.client.fetchMessages(oh).ignore();
      final batch = await nextBatch(rig, 2);
      final before = rig.states.length;

      if (!whileBlocked) await rig.client.reregisterLostHandle(oh);
      rig.client.confirmReceived(batch.id, stored: false);
      if (whileBlocked) {
        expect(oh.lastCursor, stored);
        await rig.client.reregisterLostHandle(oh);
      }
      await settle();

      expect(oh.lastCursor, 0);
      final reported = rig.states.skip(before).whereType<OhMailboxUpdate>();
      expect(reported, isNotEmpty);
      expect(reported.map((u) => u.lastCursor), everyElement(0));
    });
  }

  test('a mailbox lifetime is not longer than the one asked for', () async {
    final rig = await Rig.create();
    final node = rig.socket.onCommandFrame!;
    final year = const Duration(days: 365).inMilliseconds;
    rig.socket.onCommandFrame = (command, payload) {
      if (command != 150) return node(command, payload);
      rig.socket.replyCommand(
        151,
        (RegisterOhResponse()
              ..status = Status.OK
              ..expiresAtMs = fixnum.Int64(
                DateTime.now().millisecondsSinceEpoch + year,
              ))
            .writeToBuffer(),
      );
    };
    final oh = await derived(rig);
    expect(await rig.client.renewOutboundHandle(oh), isTrue);
    expect(
      oh.expiresAtMs,
      lessThan(DateTime.now().millisecondsSinceEpoch + year ~/ 2),
    );
  });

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
  // one per message a committed batch reported
  final rows = <String>[];
  final mailbox = <(int, MailItem)>[];
  var sequence = 0;
  var rig = await withApp();
  final partner = rig.partner;
  var oh = await derived(rig);
  var readDeposits = 0;
  var nodeAcks = 0;
  var answered = 0;
  var over = true;
  Future<Object?>? fetch;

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
      if (command == 150) {
        renewed(rig);
      } else if (command == 152) {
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
          nodeAcks++;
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
    oh = await derived(rig)
      ..lastCursor = cursor;
    readDeposits = 0;
    answered = 0;
    over = true;
    serve();
  }

  void startFetch() {
    over = false;
    fetch = rig.client.fetchMessages(oh).whenComplete(() => over = true);
    fetch!.ignore();
  }

  // The chat stays blocked for a while: nothing of it may move.
  Future<void> goOnBlocked() async {
    await settle();
    final acks = nodeAcks;
    final states = rig.states.length;
    final stood = oh.lastCursor;
    for (var i = 0; i < 3; i++) {
      await rig.client.renewOutboundHandle(oh);
      await rig.client.fetchMessages(oh);
      await settle();
    }
    expect(nodeAcks, acks, reason: 'seed $seed');
    expect(oh.lastCursor, stood, reason: 'seed $seed');
    expect(
      rig.states
          .skip(states)
          .where(
            (u) =>
                u is ReceivedBatch ||
                u is OhMailboxUpdate && u.lastCursor != 0 ||
                u is RatchetStateUpdate ||
                u is DecryptedMessage,
          ),
      isEmpty,
      reason: 'seed $seed',
    );
  }

  serve();
  var written = 0;
  for (var step = 0; step < 80; step++) {
    if (written < 4 && (random.nextBool() || mailbox.isEmpty)) {
      written++;
      mailbox.add((
        ++sequence,
        rig.item(await partner.encrypt(chat(written, 'm'), channelId)),
      ));
    }
    if (written == 4 && rows.length == 4) break;
    if (over) startFetch();
    await waitFor(() => over || batches(rig).length > answered);
    if (batches(rig).length == answered) continue;
    final batch = batches(rig)[answered++];
    // Something else of the chat, which collects behind the open batch.
    if (random.nextInt(3) == 0) await rig.client.renewOutboundHandle(oh);
    // 0: killed before the write, 1: a write fails, 2: killed after it
    final fate = step < 50 ? random.nextInt(8) : 7;
    if (fate == 0) {
      await restart();
      continue;
    }
    if (fate == 1) {
      // Else a fetch may still be out.
      if (random.nextBool()) await settle();
      rig.client.confirmReceived(batch.id, stored: false);
      if (seed.isEven) {
        await fetch;
        await goOnBlocked();
      }
      await restart();
      continue;
    }
    for (final update in batch.updates) {
      if (update is DecryptedMessage) rows.add(update.id);
      if (update is RatchetStateUpdate) ratchet = update.stateJson;
      if (update is OhMailboxUpdate) cursor = update.lastCursor;
    }
    if (fate == 2) {
      await restart();
      continue;
    }
    rig.client.confirmReceived(batch.id);
    await settle();
    await check();
  }
  expect(rows, hasLength(4), reason: 'seed $seed: lost or stored twice');
  expect(rows.toSet(), hasLength(4), reason: 'seed $seed: stored twice');
  await rig.client.disconnect();
}
