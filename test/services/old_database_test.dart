// A 1:1 chat after an older copy of one phone's database file is put back:
// real database files, the app's restore and store path and the ratchet the
// client runs, restored from what the database holds. The network is left out.
// The app confirms every message it receives with an item of its own; where a
// test does not say "confirmation", none of these goes.

import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

final _chat = '00112233' * 8;
final _key = List<int>.generate(32, (i) => i);

class Phone {
  Phone(this.file, {required this.creator});

  final File file;
  final bool creator;
  late AppDatabase _db;
  late MessageSyncService _sync;
  late FakeRedPandaClient _client;
  late RatchetSession _session;
  int _sent = 0;

  AppDatabase get database => _db;

  File get _copy => File('${file.path}.copy');

  /// A start of the app: the stored state goes to the client.
  Future<void> start() async {
    _db = AppDatabase.forTesting(NativeDatabase(file));
    _client = FakeRedPandaClient();
    final messages = MessageRepository(_db);
    final groups = GroupRepository(_db);
    _sync = MessageSyncService(
      _client,
      messages,
      OutboundHandleRepository(_db),
      _db,
      groups,
      OutboxService(messages, _client, groups),
    );
    if ((await _db.select(_db.channels).get()).isEmpty) {
      await _db
          .into(_db.channels)
          .insert(
            ChannelsCompanion.insert(
              conversationId: _chat,
              label: 'Contact',
              encryptionKey: HEX.encode(_key),
              authPublicKey: '01' * 32,
            ),
          );
    }
    await _sync.restorePersistedState();
    final stored = _client.channelRegistrations.single.ratchetState;
    _session = stored == null
        ? await RatchetSession.create(
            channelKey: _key,
            isChannelCreator: creator,
          )
        : RatchetSession.fromJson(stored);
  }

  Future<void> stop() async {
    await _sync.dispose();
    await _client.disconnect();
    await _db.close();
  }

  Future<void> backUp() async {
    await stop();
    await file.copy(_copy.path);
    await start();
  }

  Future<void> putBack() async {
    await stop();
    await _copy.copy(file.path);
    await start();
  }

  Future<void> _store() => _sync.handleRatchetStateUpdate(
    RatchetStateUpdate(channelId: _chat, stateJson: _session.toStored()),
  );

  Future<Uint8List> send() async {
    final payload = await _session.encrypt(
      ChannelMessage(
        messageId: Uint8List(16)
          ..[0] = creator ? 1 : 2
          ..[1] = _sent >> 8
          ..[2] = _sent++,
        timestampMs: 0,
        content: 'text',
      ),
      _chat,
    );
    await _store();
    return payload;
  }

  /// False where the client would log and drop the item.
  Future<bool> receive(Uint8List payload) async {
    try {
      await _session.decrypt(payload, _chat);
    } on Exception {
      return false;
    }
    await _store();
    return true;
  }
}

void main() {
  late Directory directory;
  late Phone a;
  late Phone b;

  setUp(() async {
    ensureSqlite3();
    directory = Directory.systemTemp.createTempSync('old_database');
    a = Phone(File('${directory.path}/a.sqlite'), creator: true);
    b = Phone(File('${directory.path}/b.sqlite'), creator: false);
    await a.start();
    await b.start();
  });

  tearDown(() async {
    await a.stop();
    await b.stop();
    directory.deleteSync(recursive: true);
  });

  Future<bool> pass(Phone from, Phone to) async =>
      to.receive(await from.send());

  /// [turns] names the senders: `a` or `b`. Which of them arrived.
  Future<String> exchange(String turns) async {
    final arrived = StringBuffer();
    for (final sender in turns.split('')) {
      final ok = sender == 'a' ? await pass(a, b) : await pass(b, a);
      arrived.write(ok ? sender : '-');
    }
    return arrived.toString();
  }

  /// A message and the confirmation which the receiver sends back by itself.
  Future<String> confirmed(String sender) async {
    final (from, to) = sender == 'a' ? (a, b) : (b, a);
    final ok = await pass(from, to);
    if (ok) await pass(to, from);
    return ok ? sender : '-';
  }

  /// Both have written and answered before the copy is made.
  Future<void> established(String turns) async {
    expect(await exchange(turns), turns);
  }

  Future<String> journalMode() async {
    final rows = await a.database.customSelect('PRAGMA journal_mode').get();
    return rows.single.data.values.single as String;
  }

  test('the database keeps a rollback journal, no write-ahead log', () async {
    expect(await journalMode(), 'delete');
  });

  test('An older database put back after it sent three more: the contact drops '
      'its next three, then they arrive', () async {
    await established('abab');
    await a.backUp();
    await established('aaa');
    await a.putBack();

    expect(await exchange('aaaaa'), '---aa');
    expect(await exchange('bbabab'), 'bbabab');
  });

  test('An older database put back after the contact alone sent 512 more: '
      'everything arrives', () async {
    await established('abab');
    await a.backUp();
    await established('b' * 512);
    await a.putBack();

    expect(await exchange('bbaaabab'), 'bbaaabab');
  });

  test('An older database put back after the contact alone sent 513 more: '
      'nothing of the contact arrives any more, its own messages do', () async {
    await established('abab');
    await a.backUp();
    await established('b' * 513);
    await a.putBack();

    expect(await exchange('bbaaababab'), '--aaa-a-a-');
  });

  test('An older database put back after an answer it had not answered yet: '
      'one message is lost, then everything arrives', () async {
    await established('baba');
    await a.backUp();
    await established('ab');
    await a.putBack();

    expect(await exchange('aaabbbabab'), '-aabbbabab');
  });

  for (final (before, after) in [
    ('abab', 'aba'),
    ('abab', 'abab'),
    ('abab', 'baba'),
    ('baba', 'ba'),
  ]) {
    test('An older database put back after it answered an answer ($before, '
        'then $after): nothing arrives in either direction', () async {
      await established(before);
      await a.backUp();
      await established(after);
      await a.putBack();

      expect(await exchange('aaabbbababab'), '-' * 12);
      expect(await exchange('bbbaaabababa'), '-' * 12);
    });
  }

  test('An older database put back after one message and its confirmation: one '
      'message is lost, then everything arrives', () async {
    await established('abab');
    await a.backUp();
    expect(await confirmed('a'), 'a');
    await a.putBack();

    final arrived = [for (final t in 'aaabbbab'.split('')) await confirmed(t)];
    expect(arrived.join(), '-aabbbab');
  });

  for (final after in ['aa', 'ab', 'bb']) {
    test('An older database put back after two confirmed messages ($after): '
        'nothing arrives in either direction', () async {
      await established('abab');
      await a.backUp();
      for (final t in after.split('')) {
        expect(await confirmed(t), t);
      }
      await a.putBack();

      for (final turns in ['aaabbbab', 'bbbaaaba']) {
        final arrived = [for (final t in turns.split('')) await confirmed(t)];
        expect(arrived.join(), '-' * 8);
      }
    });
  }

  test('Two phones with the same database: the contact drops a repeated '
      'counter, and after a few turns one of the two is cut off', () async {
    await established('abab');
    await a.backUp();
    final second = Phone(File('${directory.path}/c.sqlite'), creator: true);
    await File('${a.file.path}.copy').copy(second.file.path);
    await second.start();
    addTearDown(second.stop);

    Future<(bool, bool)> fromContact() async {
      final payload = await b.send();
      return (await a.receive(payload), await second.receive(payload));
    }

    expect(await pass(a, b), isTrue);
    expect(await fromContact(), (true, true));
    expect(await pass(second, b), isTrue);
    expect(await fromContact(), (false, true));
    expect(await pass(a, b), isFalse);
    expect(await fromContact(), (false, true));
    expect(await pass(second, b), isTrue);
  });
}
