// One app receiving pictures: its database and files, a clock for the test to
// turn and the pieces as the contact would seal them.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/repositories/picture_repository.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/services/picture_files.dart';
import 'package:redpanda/services/picture_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import 'fake_redpanda_client.dart';
import 'sign_world.dart' show FakeTimer;
import 'test_database.dart';

const chat = 'chat';
final mailbox = List.filled(20, 7);

/// Runs [onWrite] while a file is being written.
class HookedFiles extends PictureFiles {
  HookedFiles({required super.keep, super.support, required this.onWrite});

  final Future<void> Function() onWrite;

  @override
  Future<void> write(String name, Uint8List bytes) async {
    await onWrite();
    await super.write(name, bytes);
  }
}

class PictureClient extends FakeRedPandaClient {
  final status = StreamController<ConnectionStatus>.broadcast(sync: true);
  bool connected = true;
  Object? failure;
  final reports = <(String, PictureReport, int)>[];

  /// Awaited by every deposit of a piece.
  Future<void> Function()? onPiece;

  @override
  Future<void> sendPicturePiece(
    String conversationId,
    Uint8List bytes, {
    required int turn,
  }) async => onPiece?.call();

  @override
  Stream<ConnectionStatus> get connectionStatus => Stream.multi((out) {
    out.add(
      connected ? ConnectionStatus.connected : ConnectionStatus.disconnected,
    );
    final sub = status.stream.listen(out.add);
    out.onCancel = sub.cancel;
  });

  @override
  Future<void> sendPictureReport(
    String conversationId,
    PictureReport report, {
    required int turn,
    DateTime? deadline,
  }) async {
    final error = failure;
    if (error != null) throw error;
    reports.add((conversationId, report, turn));
  }
}

/// A picture as its sender has it.
class Sent {
  Sent(int number, {int length = 1000, List<int> start = const [0xff, 0xd8]}) {
    bytes = Uint8List.fromList([
      ...start,
      0xff,
      for (var i = start.length + 1; i < length; i++) (i + number) % 251,
    ]);
    reference = ShownPicture(
      key: Uint8List(32)..[0] = number,
      size: length,
      sha256: crypto.digest.hash(bytes),
      place: MailboxPieces(
        id: Uint8List(16)..[0] = number,
        count: (length + 255) ~/ 256,
        pieceSize: 256,
      ),
    );
    id = PictureRepository.hex(reference.place.id);
    messageId = 'aa${number.toRadixString(16).padLeft(30, '0')}';
  }

  late final Uint8List bytes;
  late final ShownPicture reference;
  late final String id;
  late final String messageId;

  int get count => reference.place.count;

  Future<Uint8List> piece(int index) => PicturePieces.seal(
    channelId: chat,
    picture: reference,
    index: index,
    bytes: PicturePieces.slice(reference, bytes, index),
  );
}

class World {
  World._(this.support);

  final Directory support;
  final db = createTestDatabase();
  final client = PictureClient();
  final base = DateTime(2030);

  /// Time passed, and how far the clock of the device is off.
  Duration time = Duration.zero;
  Duration skew = Duration.zero;
  Duration _bootedAt = Duration.zero;
  final timers = <FakeTimer>[];

  /// What the header of a joined picture says.
  (int, int)? dimensions = (100, 100);

  Future<void> Function()? onWrite;

  late MessageRepository messages;
  late PictureService service;
  late OutboxService outbox;
  late MessageSyncService sync;

  DateTime get wall => base.add(time + skew);

  static Future<World> create() async {
    final support = await Directory.systemTemp.createTemp('pictures');
    final world = World._(support);
    await world.addChat(chat);
    await world.db
        .into(world.db.outboundHandles)
        .insert(
          OutboundHandlesCompanion.insert(
            ohId: PictureRepository.hex(mailbox),
            keypairBytes: Uint8List.fromList(List.filled(32, 1)),
            serverEndpoint: 'node:1',
            expiresAt: DateTime(2100),
            conversationId: const Value(chat),
          ),
        );
    await world.boot();
    addTearDown(() async {
      await world.service.dispose();
      await world.db.close();
      await support.delete(recursive: true);
    });
    return world;
  }

  Future<void> addChat(String id) => db
      .into(db.channels)
      .insert(
        ChannelsCompanion.insert(
          conversationId: id,
          label: id,
          encryptionKey: '00' * 32,
          authPublicKey: '00' * 32,
        ),
      );

  Future<void> boot() async {
    _bootedAt = time;
    timers.clear();
    final repository = PictureRepository(db);
    messages = MessageRepository(db, now: () => wall);
    final groups = GroupRepository(db);
    outbox = OutboxService(messages, client, groups, pictures: repository);
    service = PictureService(
      client,
      repository,
      messages,
      outbox,
      files: HookedFiles(
        onWrite: () async => onWrite?.call(),
        keep: () => PictureService.fileNames(repository),
        support: () async => support,
      ),
      now: () => wall,
      elapsed: () => time - _bootedAt,
      createTimer: (wait, run) {
        final timer = FakeTimer(time + wait, run);
        timers.add(timer);
        return timer;
      },
      sizeOf: (_) async => dimensions,
    );
    sync = MessageSyncService(
      client,
      messages,
      OutboundHandleRepository(db),
      db,
      groups,
      outbox,
      pictures: service,
    );
    service.start();
    await service.idle;
  }

  Future<void> restart() async {
    await service.dispose();
    await boot();
  }

  Future<void> advance(Duration by) async {
    final end = time + by;
    while (true) {
      await service.idle;
      final due = timers.where((t) => t.isActive && t.due <= end).toList()
        ..sort((a, b) => a.due.compareTo(b.due));
      if (due.isEmpty) break;
      if (due.first.due > time) time = due.first.due;
      due.first
        ..isActive = false
        ..run();
    }
    time = end;
    await service.idle;
  }

  Future<void> connect(bool on) async {
    client.connected = on;
    client.status.add(
      on ? ConnectionStatus.connected : ConnectionStatus.disconnected,
    );
    await service.idle;
  }

  /// The own mailbox says "nothing more".
  Future<void> drain() async {
    service.drained(
      MailboxDrained(
        conversationId: chat,
        ohId: mailbox,
        askedAtMs: wall.millisecondsSinceEpoch,
      ),
    );
    await service.idle;
  }

  Future<void> reference(
    Sent sent, {
    String? messageId,
    String to = chat,
    PictureReference? picture,
  }) async {
    await sync.handleIncomingMessage(
      DecryptedMessage(
        id: messageId ?? sent.messageId,
        channelId: to,
        body: MessageBody(text: 'look', picture: picture ?? sent.reference),
      ),
    );
    await service.idle;
  }

  Future<void> item(Uint8List bytes) async {
    final follow = await db.transaction(
      () => service.store(
        PicturePieceReceived(conversationId: chat, bytes: bytes),
      ),
    );
    await follow?.call();
    await service.idle;
  }

  Future<void> pieces(Sent sent, Iterable<int> indexes) async {
    for (final i in indexes) {
      await item(await sent.piece(i));
    }
  }

  Future<PictureRow?> row(Sent sent) =>
      PictureRepository(db).incoming(chat, sent.id);

  Future<int> get stored async =>
      (await db.select(db.storedPieces).get()).length;

  Future<int> get resends => messages.resendCount(chat, '');

  File file(Sent sent) => File(
    '${support.path}/pictures/'
    '${PictureFiles.name(chat, sent.id, outgoing: false)}',
  );

  /// The entries of the newest report.
  List<PictureStatus> get report => client.reports.last.$2.pictures;
}
