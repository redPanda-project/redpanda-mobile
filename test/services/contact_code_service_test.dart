import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/contact_code_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

void main() {
  late AppDatabase db;
  late FakeRedPandaClient client;
  late DriftChannelRepository channels;
  var registrations = 0;

  ContactCodeService newService() => ContactCodeService(
    channels,
    (_) async {},
    OutboundHandleRepository(db),
    client,
  );

  setUp(() {
    db = createTestDatabase();
    registrations = 0;
    client = FakeRedPandaClient()
      ..ohRegistrationFactory = (channelId) async {
        registrations++;
        final keypair = await OHKeypair.generate();
        return OHRegistration(
          ohId: OHRegistration.idFor(keypair.publicKeyBytes, protocol24: false),
          keypair: keypair,
          expiresAtMs: DateTime.now()
              .add(const Duration(days: 7))
              .millisecondsSinceEpoch,
          channelId: channelId,
          serverEndpoint: 'localhost:59558',
        );
      };
    channels = DriftChannelRepository(db);
  });

  tearDown(() async {
    await client.disconnect();
    await db.close();
  });

  Future<List<ChannelRow>> rows() => db.select(db.channels).get();

  test('the same code until somebody has used it', () async {
    final service = newService();
    final both = await Future.wait([service.openCode(), service.openCode()]);
    expect(both[1].id, both[0].id);
    expect((await service.openCode()).id, both[0].id);
    // After a restart of the app.
    expect((await newService().openCode()).id, both[0].id);
    expect(await rows(), hasLength(1));

    await Future.wait([
      service.ensureMailbox(both[0].id),
      service.ensureMailbox(both[0].id),
    ]);
    expect(await service.ensureMailbox(both[0].id), isTrue);
    expect(registrations, 1);
  });

  test('an unused code is no contact; a message or a counterpart makes it '
      'one and the next code is new', () async {
    final service = newService();
    final first = await service.openCode();
    expect(await channels.watchUnusedCodes().first, {first.id});

    final hidden = expectLater(
      channels.watchUnusedCodes(),
      emitsThrough(isEmpty),
    );
    final used = expectLater(
      channels.watchCodeUsed(first.id),
      emitsInOrder([false, true]),
    );
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: first.id,
            content: 'hi',
            timestamp: DateTime.now(),
            status: 0,
            type: 0,
          ),
        );
    await hidden;
    await used;
    expect((await rows()).single.label, unnamedContact);

    final second = await service.openCode();
    expect(second.id, isNot(first.id));

    await (db.update(db.channels)
          ..where((t) => t.conversationId.equals(second.id)))
        .write(const ChannelsCompanion(counterpartOhId: Value('00')));
    expect((await service.openCode()).id, isNot(second.id));
  });

  test('a new code replaces the shown one; the old one still counts', () async {
    final service = newService();
    final first = await service.openCode();
    final second = await service.newCode();
    expect(second.id, isNot(first.id));
    expect((await service.openCode()).id, second.id);
    expect(await channels.watchUnusedCodes().first, {first.id, second.id});
  });

  test('a code older than seven days is not shown again', () async {
    final service = newService();
    final first = await service.openCode();
    Future<void> createdAt(Duration age) => db
        .update(db.channels)
        .write(
          ChannelsCompanion(lastSeen: Value(DateTime.now().subtract(age))),
        );

    // A clock set back.
    await createdAt(const Duration(days: -30));
    expect((await service.openCode()).id, first.id);
    await createdAt(const Duration(days: 6));
    expect((await service.openCode()).id, first.id);
    await createdAt(const Duration(days: 8));
    expect((await service.openCode()).id, isNot(first.id));
    expect(await channels.watchUnusedCodes().first, contains(first.id));
  });

  test('a channel of an earlier version is never reused', () async {
    final old = await Channel.generate('Mia');
    await channels.addChannel(old);
    expect((await newService().openCode()).id, isNot(old.id));
    expect(await channels.isOwnUnusedCode(old.id), isFalse);
  });

  test('a given name stays when the code is scanned again, and naming makes '
      'a contact', () async {
    final code = await newService().openCode();
    expect(await channels.isOwnUnusedCode(code.id), isTrue);
    await channels.setName(code.id, 'Tom');
    expect(await channels.watchUnusedCodes().first, isEmpty);

    await channels.addChannel(await Channel.fromJson(code.toJson()));
    expect((await rows()).single.label, 'Tom');
  });

  test('the code carries the own name', () {
    final code = jsonDecode(contactCode('Nora', 'ab')) as Map<String, dynamic>;
    expect(code, {'v': 4, 'l': 'Nora', 'sk': 'ab'});
    // A longer name stored by an earlier version is cut.
    final long = jsonDecode(contactCode('a' * 40, 'ab')) as Map;
    expect(long['l'], 'a' * 16);
  });
}
