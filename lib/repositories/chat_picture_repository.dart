import 'package:redpanda/database/database.dart';

/// The pictures of a chat by their message and direction, as the chat shows
/// them.
typedef ChatPictures = Map<(String, bool), PictureRow>;

class ChatPictureRepository {
  ChatPictureRepository(this._db);

  final AppDatabase _db;

  Stream<ChatPictures> watch(String chat) =>
      (_db.select(
        _db.pictures,
      )..where((t) => t.conversationId.equals(chat))).watch().map(
        (rows) => {for (final row in rows) (row.messageId, row.outgoing): row},
      );
}
