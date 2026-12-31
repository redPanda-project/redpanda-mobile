// A 1:1 chat with pictures on screen: made-up rows, files from a map and a
// picker and a sender which only note what they are asked.

import 'dart:async';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:hex/hex.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/picture_repository.dart';
import 'package:redpanda/screens/chat/chat_screen.dart';
import 'package:redpanda/screens/chat/picture_providers.dart';
import 'package:redpanda/services/gallery_saver.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/services/picture_files.dart';
import 'package:redpanda/services/picture_picker.dart';
import 'package:redpanda/services/picture_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

const pictureChat = 'chat-mia';

/// A drawing of hills under a sun, nothing of a real photo.
Uint8List drawnPicture({int width = 640, int height = 480}) {
  final picture = img.Image(width: width, height: height);
  img.fill(picture, color: img.ColorRgb8(178, 208, 226));
  img.fillCircle(
    picture,
    x: width * 3 ~/ 4,
    y: height ~/ 4,
    radius: height ~/ 10,
    color: img.ColorRgb8(244, 214, 140),
  );
  for (final (x, y, radius, color) in [
    (width ~/ 4, height, height * 5 ~/ 9, img.ColorRgb8(128, 164, 128)),
    (
      width * 4 ~/ 5,
      height * 9 ~/ 8,
      height * 5 ~/ 9,
      img.ColorRgb8(96, 136, 108),
    ),
  ]) {
    img.fillCircle(picture, x: x, y: y, radius: radius, color: color);
  }
  return img.encodeJpg(picture, quality: 70);
}

class FakePicker extends PicturePicker {
  Uint8List? picked;
  Uint8List? lost;
  PicturePickFailure? failure;
  final sources = <ImageSource>[];
  int lostAsked = 0;

  /// Run while the camera or gallery is open.
  Future<void> Function()? whileOpen;

  @override
  Future<Uint8List?> pick(ImageSource source) async {
    sources.add(source);
    await whileOpen?.call();
    final why = failure;
    if (why != null) throw PicturePickException(why);
    return picked;
  }

  @override
  Future<Uint8List?> retrieveLost() async {
    lostAsked++;
    return lost;
  }
}

class FakeSaver extends GallerySaver {
  final saved = <Uint8List>[];
  GallerySaveFailure? failure;

  @override
  Future<void> save(Uint8List jpeg) async {
    final why = failure;
    if (why != null) throw GallerySaveException(why);
    saved.add(jpeg);
  }
}

class RecordingPictures extends PictureService {
  RecordingPictures(RedPandaClient client, AppDatabase db)
    : super(
        client,
        PictureRepository(db),
        MessageRepository(db),
        OutboxService(MessageRepository(db), client, GroupRepository(db)),
      );

  final sends = <(String, Uint8List, String)>[];
  Object? failure;

  /// What each of [sends] answered.
  final replies = <String?>[];

  /// Holds the send back, to fail or end it later.
  Completer<void>? gate;

  @override
  Future<int> send(
    String chat,
    Uint8List jpeg,
    String caption, {
    String? replyTo,
  }) async {
    await gate?.future;
    final why = failure;
    if (why != null) throw why;
    sends.add((chat, jpeg, caption));
    replies.add(replyTo);
    return sends.length;
  }
}

/// The rows of a chat with Mia, its files and the fakes around it.
class PictureChat {
  PictureChat(this.db, this.client) : sender = RecordingPictures(client, db);

  final AppDatabase db;
  final RedPandaClient client;
  final RecordingPictures sender;
  final picker = FakePicker();
  final saver = FakeSaver();
  final files = <String, Uint8List>{};

  /// What the preparing hands out; null for the original.
  Future<Uint8List> Function(Uint8List)? prepare;

  int _number = 0;

  Future<void> create({String name = 'Mia'}) => db
      .into(db.channels)
      .insert(
        ChannelsCompanion.insert(
          conversationId: pictureChat,
          label: name,
          encryptionKey: HEX.encode(List.generate(32, (i) => i)),
          authPublicKey: HEX.encode(List.generate(32, (i) => i + 1)),
        ),
      );

  Future<int> text(
    String content, {
    bool mine = false,
    int? status,
    int type = MessageType.text,
    DateTime? at,
    String? messageId,
    int? readState,
  }) => db
      .into(db.messages)
      .insert(
        MessagesCompanion.insert(
          conversationId: pictureChat,
          content: content,
          timestamp: at ?? DateTime.now(),
          status:
              status ??
              (mine ? MessageStatus.delivered : MessageStatus.received),
          type: type,
          direction: Value(
            mine ? MessageDirection.outgoing : MessageDirection.incoming,
          ),
          messageId: Value(messageId),
          readState: readState == null
              ? const Value.absent()
              : Value(readState),
        ),
      );

  /// A picture message with its row and, if [bytes] are given, its file.
  /// [state] null leaves it without a row.
  Future<String> picture({
    bool mine = false,
    int? state,
    String caption = '',
    int? status,
    DateTime? at,
    Uint8List? bytes,
    String? id,
    int? readState,
    bool row = true,
  }) async {
    final number = ++_number;
    final messageId = 'message-$number';
    final pictureId = id ?? number.toRadixString(16).padLeft(32, '0');
    await text(
      caption,
      mine: mine,
      status: status,
      type: MessageType.picture,
      at: at,
      messageId: messageId,
      readState: readState,
    );
    if (row) {
      await db
          .into(db.pictures)
          .insert(
            PicturesCompanion.insert(
              conversationId: pictureChat,
              id: pictureId,
              outgoing: mine,
              messageId: messageId,
              size: 100,
              pieceCount: 1,
              pieceSize: 100,
              sha256: Uint8List(32),
              state:
                  state ?? (mine ? SendState.complete : PictureState.complete),
              pieces: Uint8List(1),
              lastAt: 0,
              createdAt: 0,
            ),
          );
    }
    final name = PictureFiles.name(pictureChat, pictureId, outgoing: mine);
    if (bytes != null) files[name] = bytes;
    return pictureId;
  }

  Future<void> setState(String id, int state) =>
      (db.update(db.pictures)..where((t) => t.id.equals(id))).write(
        PicturesCompanion(state: Value(state)),
      );

  List<Override> get overrides => [
    dbProvider.overrideWithValue(db),
    redPandaClientProvider.overrideWithValue(client),
    picturePickerProvider.overrideWithValue(picker),
    picturePreparerProvider.overrideWithValue(
      (bytes) => prepare?.call(bytes) ?? Future.value(bytes),
    ),
    pictureServiceProvider.overrideWithValue(sender),
    gallerySaverProvider.overrideWithValue(saver),
    pictureReaderProvider.overrideWithValue((name) async => files[name]),
  ];

  Widget app({
    bool open = true,
    ThemeData? theme,
    double scale = 1,
    String chat = pictureChat,
  }) => ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: open ? ChatScreen(conversationId: chat) : const Scaffold(),
    ),
  );
}
