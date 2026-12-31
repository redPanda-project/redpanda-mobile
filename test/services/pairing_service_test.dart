import 'dart:async';

import 'package:redpanda/shared/providers.dart';
import 'package:redpanda/repositories/chat_light_repository.dart';
import 'package:redpanda/domain/aurora_look.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/pairing_record.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/repositories/profile_repository.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/services/pairing_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

class _Client extends FakeRedPandaClient {
  /// The stored record at the time of each send.
  final storedAtSend = <PairingRecord>[];
  late AppDatabase db;

  /// Holds the next send open; it then ends without having encrypted.
  Completer<void>? hold;

  @override
  Future<void> sendPairing(
    String channelId, {
    List<int>? commit,
    List<int>? nonce,
  }) async {
    final row = await (db.select(
      db.channels,
    )..where((t) => t.conversationId.equals(channelId))).getSingle();
    storedAtSend.add(PairingRecord.fromColumn(row.pairing!));
    final held = hold;
    if (held != null) {
      hold = null;
      await held.future;
      throw PairingSendException(channelId, 'removed');
    }
    await super.sendPairing(channelId, commit: commit, nonce: nonce);
  }
}

void main() {
  late AppDatabase db;
  late _Client client;
  late DateTime now;
  late MessageRepository messages;
  late OutboxService outbox;
  late PairingService pairing;
  late MessageSyncService sync;
  late DriftChannelRepository channels;

  void build() {
    pairing = PairingService(db, messages, client, outbox, now: () => now);
    sync = MessageSyncService(
      client,
      messages,
      OutboundHandleRepository(db),
      db,
      GroupRepository(db),
      outbox,
      pairing: pairing,
    )..start();
  }

  setUp(() {
    db = createTestDatabase();
    client = _Client()..db = db;
    now = DateTime(2026, 6, 1);
    messages = MessageRepository(db);
    outbox = OutboxService(messages, client, GroupRepository(db));
    channels = DriftChannelRepository(db);
    build();
  });

  tearDown(() async {
    pairing.stop();
    await sync.stop();
    await outbox.dispose();
    await db.close();
  });

  Future<ChannelRow> row(String id) => (db.select(
    db.channels,
  )..where((t) => t.conversationId.equals(id))).getSingle();

  Future<PairingRecord> record(String id) async =>
      PairingRecord.fromColumn((await row(id)).pairing!);

  Future<void> until(FutureOr<bool> Function() done) async {
    for (var i = 0; i < 500; i++) {
      if (await done()) return;
      await pumpEventQueue();
    }
    fail('the condition never held');
  }

  /// A chat of this device, scanned or shown, and the contact's side of it.
  Future<_Chat> newChat({bool creator = false}) async {
    var channel = await Channel.generate('Mia');
    if (!creator) channel = await Channel.fromJson(channel.toJson());
    await channels.addChannel(channel);
    await until(() => client.channelKeys.containsKey(channel.id));
    await pairing.settled;
    return _Chat(
      channel.id,
      RatchetSession.fromJson((await row(channel.id)).ratchetState!),
      await RatchetSession.create(
        channelKey: channel.encryptionKey,
        isChannelCreator: !creator,
      ),
      creator
          ? PairingState.joiner(channel.id)
          : PairingState.creator(channel.id),
    );
  }

  /// What the app sends reaches the contact.
  Future<void> toContact(_Chat chat, PairingMessage message) async {
    final payload = await chat.app.encrypt(_message(message), chat.id);
    client.stateController.add(
      RatchetStateUpdate(channelId: chat.id, stateJson: chat.app.toStored()),
    );
    await chat.contact.decrypt(payload, chat.id);
    chat.state = chat.state
        .receive(message, RatchetSession.bindingOf(chat.contact.toStored()))
        .state;
  }

  /// The contact's message reaches the app.
  Future<void> toApp(_Chat chat) async {
    final message = chat.state.outgoing!;
    final payload = await chat.contact.encrypt(_message(message), chat.id);
    await chat.app.decrypt(payload, chat.id);
    client.stateController
      ..add(
        RatchetStateUpdate(channelId: chat.id, stateJson: chat.app.toStored()),
      )
      ..add(
        PairingReceived(
          channelId: chat.id,
          commit: message.commit,
          nonce: message.nonce,
        ),
      );
  }

  PairingMessage sent() {
    final last = client.sentPairings.last;
    return PairingMessage.of(last.commit, last.nonce)!;
  }

  /// The whole exchange with the app as scanner.
  Future<void> exchange(_Chat chat) async {
    await toContact(chat, sent());
    await toApp(chat);
    await until(() => client.sentPairings.last.nonce != null);
    await toContact(chat, sent());
  }

  test(
    'the own name goes to the client at the start and on a change',
    () async {
      final profile = ProfileRepository(db);
      await until(() => client.ownNames.isNotEmpty);
      expect(client.ownNames, [null]);

      await profile.setOwnName('Ben');
      await until(() => client.ownNames.last == 'Ben');
      await profile.setOwnName('Benno');
      await until(() => client.ownNames.last == 'Benno');
    },
  );

  test('a received name is shown, a later one too, one typed stays', () async {
    final chat = await newChat(creator: true);
    void arrives(String name) => client.stateController.add(
      ContactNameUpdate(channelId: chat.id, name: name),
    );

    arrives('Nora\n\u202Eb');
    await until(() async => (await row(chat.id)).label == 'Nora b');
    arrives('Nore');
    await until(() async => (await row(chat.id)).label == 'Nore');

    await channels.setName(chat.id, 'Aunt');
    arrives('Nora');
    await pumpEventQueue(times: 100);
    await sync.stop();
    expect((await row(chat.id)).label, 'Aunt');
  });

  test('the chat pictures learn the light once there are words', () async {
    final container = ProviderContainer(
      overrides: [dbProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    Map<String, int>? lights;
    container.listen(
      chatLightsProvider,
      (_, next) => lights = next.value,
      fireImmediately: true,
    );
    final chat = await newChat();
    await until(() => lights != null);
    expect(lights, isEmpty);

    await exchange(chat);
    await until(() => lights!.isNotEmpty);
    final light = (await record(chat.id)).state.result!.light;
    expect(
      AuroraLook.palettes[lights![chat.id]!],
      AuroraLook.from(light).palette,
    );
  });

  test('a send is stored before it goes out', () async {
    final chat = await newChat();

    expect(client.sentPairings, hasLength(1));
    expect(client.sentPairings.single.commit, isNotNull);
    final stored = client.storedAtSend.single;
    expect(stored.sends, 1);
    expect(stored.sentAt, now);
    expect(stored.state.outgoing!.commit, client.sentPairings.single.commit);
    expect((await record(chat.id)).state.toJson(), stored.state.toJson());
  });

  test('both get the same words, and comparing them is kept', () async {
    final chat = await newChat();
    final views = <PairingView>[];
    final subscription = pairing.watch(chat.id).listen(views.add);
    await until(() => views.isNotEmpty);
    expect(views.single, isA<PairingWaiting>());

    await exchange(chat);
    await until(() => views.last is PairingWords);
    final words = views.last as PairingWords;
    expect(words.words, chat.state.result!.words);
    expect(words.light, chat.state.result!.light);
    expect(words.compared, isFalse);

    await pairing.confirmCompared(chat.id);
    await until(() => (views.last as PairingWords).compared);
    expect((views.last as PairingWords).comparedAt, now);
    await subscription.cancel();
  });

  test(
    'the day of the comparison stays when the record is written again',
    () async {
      final chat = await newChat();
      await toContact(chat, sent());
      await toApp(chat);
      await until(() async => (await record(chat.id)).state.result != null);
      final day = now;
      await pairing.confirmCompared(chat.id);

      now = now.add(const Duration(days: 2));
      await pairing.confirmCompared(chat.id);
      final before = (await record(chat.id)).sends;
      // The contact repeats, which is answered and stored.
      await toApp(chat);
      await until(() async => (await record(chat.id)).sends > before);
      await pairing.settled;

      final after = await record(chat.id);
      expect(after.sends, before + 1);
      expect(after.compared, isTrue);
      expect(after.comparedAt, day);
    },
  );

  test('a record without the day of the comparison still reads', () async {
    final chat = await newChat();
    final column = (await row(chat.id)).pairing!;
    expect(column, isNot(contains('comparedAt')));
    final old = column.replaceFirst('"compared":false', '"compared":true');

    final read = PairingRecord.fromColumn(old);

    expect(read.compared, isTrue);
    expect(read.comparedAt, isNull);
    expect(read.toColumn(), old);
  });

  test('the creator reveals its number only once the binding is stored and '
      'ends with the same words', () async {
    final chat = await newChat(creator: true);
    expect(client.sentPairings, isEmpty);

    await toApp(chat);
    await until(() => client.sentPairings.isNotEmpty);
    expect(client.storedAtSend.single.state.outgoing, isNotNull);
    await toContact(chat, sent());
    await toApp(chat);

    await until(() async => (await record(chat.id)).state.result != null);
    expect(
      (await record(chat.id)).state.result!.words,
      chat.state.result!.words,
    );
  });

  test(
    'a restart repeats the same message when it is due, not before',
    () async {
      final chat = await newChat();
      pairing.stop();
      await sync.stop();
      build();
      await sync.restorePersistedState();

      await pairing.tick();
      await pairing.settled;
      expect(client.sentPairings, hasLength(1));

      now = now.add(pairingMinGap);
      await pairing.tick();
      await pairing.settled;
      expect(client.sentPairings, hasLength(2));
      expect(client.sentPairings.last.commit, client.sentPairings.first.commit);
      expect((await record(chat.id)).sends, 2);
    },
  );

  test('only a send which encrypted nothing is not counted', () async {
    client.pairingError = PairingSendException('c', 'no mailbox');
    final chat = await newChat();
    expect((await record(chat.id)).sends, 0);
    expect((await record(chat.id)).sentAt, isNull);

    for (final (count, error) in [
      (1, PairingSendException('c', 'lost', encrypted: true)),
      (2, TimeoutException('no answer')),
    ]) {
      client.pairingError = error;
      now = now.add(pairingMaxDelay);
      await pairing.tick();
      await pairing.settled;
      expect((await record(chat.id)).sends, count);
    }
  });

  test(
    'a chat which cannot send rests, until the contact has a new mailbox',
    () async {
      client.pairingError = PairingSendException('c', 'no mailbox');
      final chat = await newChat();
      Future<int> writes() async =>
          (await db.customSelect('SELECT total_changes() AS c').getSingle())
              .read<int>('c');
      final before = await writes();

      for (var i = 0; i < const Duration(days: 1).inSeconds ~/ 10; i++) {
        now = now.add(PairingService.checkInterval);
        await pairing.tick();
        await pairing.settled;
      }

      final attempts = client.storedAtSend.length;
      expect(attempts, inInclusiveRange(20, 40));
      expect(await writes() - before, lessThan(2 * 40));
      expect((await record(chat.id)).sends, 0);

      client.pairingError = null;
      client.stateController.add(
        CounterpartOhUpdate(channelId: chat.id, descriptors: const []),
      );
      await until(() => client.sentPairings.length == 1);
      expect(client.storedAtSend, hasLength(attempts + 1));
    },
  );

  test('a repeated reply keeps the gap', () async {
    final chat = await newChat(creator: true);
    await toApp(chat);
    await until(() => client.sentPairings.length == 1);
    Future<void> again() async {
      await pairing.onReceived(
        PairingReceived(
          channelId: chat.id,
          commit: chat.state.outgoing!.commit,
        ),
      );
      await pairing.settled;
    }

    await again();
    expect(client.sentPairings, hasLength(1));

    now = now.add(pairingMinGap);
    await again();
    expect(client.sentPairings, hasLength(2));
  });

  test(
    'only the first confirmation of an own message is a sign of life',
    () async {
      final chat = await newChat();
      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              conversationId: chat.id,
              content: 'hi',
              timestamp: DateTime.now(),
              status: MessageStatus.sent,
              type: 0,
              messageId: const Value('a'),
              lastRetryAt: Value(DateTime.now()),
            ),
          );
      void confirm(String id) => client.stateController.add(
        ChannelAckUpdate(channelId: chat.id, messageIdHex: id),
      );
      // everything before it in the chain is done once this is stored
      Future<void> chain() async {
        final marker = 'marker ${now.toIso8601String()}';
        client.stateController.add(
          RatchetStateUpdate(channelId: chat.id, stateJson: marker),
        );
        await until(() async => (await row(chat.id)).ratchetState == marker);
        await pairing.settled;
      }

      now = now.add(pairingMinGap);
      confirm('a pairing message');
      await chain();
      expect(client.sentPairings, hasLength(1));

      confirm('a');
      await until(() => client.sentPairings.length == 2);

      now = now.add(pairingMinGap);
      confirm('a');
      await chain();
      expect(client.sentPairings, hasLength(2));
    },
  );

  test(
    'a stored chat without the column stays none and sends nothing',
    () async {
      await db
          .into(db.channels)
          .insert(
            ChannelsCompanion.insert(
              conversationId: 'old',
              label: 'Mia',
              encryptionKey: '01' * 32,
              authPublicKey: '02' * 32,
            ),
          );

      await pairing.tick();
      await pairing.nudge('old');
      await pairing.onSignOfLife('old');
      await pairing.onReceived(
        PairingReceived(
          channelId: 'old',
          commit: PairingState.joiner('old').outgoing!.commit,
        ),
      );
      await pairing.settled;

      expect(await pairing.watch('old').first, isA<PairingNone>());
      expect((await row('old')).pairing, isNull);
      expect(client.sentPairings, isEmpty);
    },
  );

  test('an unreadable ratchet fails before the client gets it', () async {
    final chat = await newChat();
    pairing.stop();
    await sync.stop();
    await (db.update(
      db.channels,
    )).write(const ChannelsCompanion(ratchetState: Value('broken')));
    final failedAtHandOver = <Future<PairingRecord>>[];
    client = _FailedAtHandOver(() => failedAtHandOver.add(record(chat.id)))
      ..db = db;
    outbox = OutboxService(messages, client, GroupRepository(db));
    build();
    await sync.restorePersistedState();

    expect(failedAtHandOver, isNotEmpty);
    expect((await failedAtHandOver.first).state.failed, isTrue);
    expect(await pairing.watch(chat.id).first, isA<PairingFailed>());
  });

  test(
    'when the words appear, what was not confirmed goes again at once',
    () async {
      final chat = await newChat();
      Future<int> add(String id, int status) => db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              conversationId: chat.id,
              content: id,
              timestamp: DateTime.now(),
              status: status,
              type: 0,
              messageId: Value(id),
              retryCount: const Value(3),
              lastRetryAt: Value(DateTime.now()),
            ),
          );
      await add('a', MessageStatus.sent);
      await add('b', MessageStatus.routed);
      await add('c', MessageStatus.routed);
      await add('done', MessageStatus.delivered);
      await (db.update(db.channels)).write(
        const ChannelsCompanion(
          counterpartOhId: Value('0102030405060708090a0b0c0d0e0f1011121314'),
        ),
      );

      await exchange(chat);
      await until(() => client.sentMessages.length == 3);
      await outbox.settled;
      expect(client.sentMessages.map((m) => m.messageId), ['a', 'b', 'c']);

      client.stateController.add(
        ChannelAckUpdate(channelId: chat.id, messageIdHex: 'a'),
      );
      await until(
        () async =>
            (await db.select(db.messages).get()).first.status ==
            MessageStatus.delivered,
      );
    },
  );

  test(
    'a removed chat ends its exchange, and scanning anew starts fresh',
    () async {
      final held = client.hold = Completer<void>();
      var channel = await Channel.generate('Mia');
      channel = await Channel.fromJson(channel.toJson());
      await channels.addChannel(channel);
      await until(() => client.storedAtSend.isNotEmpty);
      final first = await record(channel.id);

      client.stateController.add(
        RatchetStateUpdate(
          channelId: channel.id,
          stateJson: (await row(channel.id)).ratchetState!,
        ),
      );
      await sync.removeContact(channel.id);
      await pairing.onSignOfLife(channel.id);
      expect(await db.select(db.channels).get(), isEmpty);

      now = now.add(pairingMinGap);
      await channels.addChannel(channel);
      final fresh = (await row(channel.id)).ratchetState;
      await until(() => client.storedAtSend.length == 2);
      // the send of the removed chat ends only now
      held.complete();
      await pairing.settled;

      final second = await record(channel.id);
      expect(second.state.toJson(), isNot(first.state.toJson()));
      expect(second.sends, 1);
      expect(second.sentAt, now);
      expect((await row(channel.id)).ratchetState, fresh);
    },
  );
}

class _FailedAtHandOver extends _Client {
  _FailedAtHandOver(this.onHandOver);

  final void Function() onHandOver;

  @override
  void addChannelKeys(
    String channelId,
    List<int> encryptionKey, {
    List<int>? channelSecret,
    String? ownDisplayName,
    List<int>? counterpartOhId,
    String? counterpartOhEndpoint,
    List<OHDescriptor>? counterpartOhSet,
    bool isChannelCreator = false,
    String? ratchetState,
    Map<String, int>? sessionTags,
    String? pendingRgbHex,
  }) {
    onHandOver();
    super.addChannelKeys(
      channelId,
      encryptionKey,
      channelSecret: channelSecret,
      isChannelCreator: isChannelCreator,
      ratchetState: ratchetState,
    );
  }
}

class _Chat {
  _Chat(this.id, this.app, this.contact, this.state);

  final String id;

  /// The ratchet of this device's network worker, and the contact's.
  final RatchetSession app;
  final RatchetSession contact;

  /// The contact's state.
  PairingState state;
}

ChannelMessage _message(PairingMessage message) => ChannelMessage(
  messageId: crypto.random.bytes(16),
  timestampMs: 1,
  content: '',
  pairingCommit: message.commit,
  pairingNonce: message.nonce,
);
