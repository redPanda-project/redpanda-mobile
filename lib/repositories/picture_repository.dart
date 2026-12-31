import 'package:drift/drift.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';

/// `Pictures.state` of a received picture.
abstract final class PictureState {
  static const int open = 0;
  static const int complete = 1;

  /// It will never be complete: unusable or given up.
  static const int refused = 2;

  /// Not complete 30 days after its message.
  static const int expired = 3;

  /// Its reference needs a newer app, or cannot be used.
  static const int needsNewerApp = 4;
  static const int unusable = 5;
}

/// `Pictures.tell`.
abstract final class PictureTell {
  static const int nothing = 0;

  /// It has just finished.
  static const int finished = 1;

  /// A piece came for a finished one.
  static const int again = 2;
}

/// Whether the bit of piece [index] is set.
bool hasPiece(Uint8List bitmap, int index) =>
    bitmap[index >> 3] & (1 << (index & 7)) != 0;

/// The rows behind the pictures. Every method which reads and then writes
/// belongs into a transaction of the caller.
class PictureRepository {
  PictureRepository(this._db) : _handles = OutboundHandleRepository(_db);

  final AppDatabase _db;
  final OutboundHandleRepository _handles;

  Future<T> transaction<T>(Future<T> Function() action) =>
      _db.transaction(action);

  Future<bool> isContact(String chat) async =>
      await (_db.select(
        _db.channels,
      )..where((t) => t.conversationId.equals(chat))).getSingleOrNull() !=
      null;

  Expression<bool> _is($PicturesTable t, String chat, String id) =>
      t.conversationId.equals(chat) &
      t.id.equals(id) &
      t.outgoing.equals(false);

  /// The received picture [id] of [chat].
  Future<PictureRow?> incoming(String chat, String id) => (_db.select(
    _db.pictures,
  )..where((t) => _is(t, chat, id))).getSingleOrNull();

  Future<void> insert(PicturesCompanion row) =>
      _db.into(_db.pictures).insert(row);

  Future<void> update(PictureRow row, PicturesCompanion values) => (_db.update(
    _db.pictures,
  )..where((t) => _is(t, row.conversationId, row.id))).write(values);

  /// Received pictures with something left to do, oldest first.
  Future<List<PictureRow>> pending() =>
      (_db.select(_db.pictures)
            ..where(
              (t) =>
                  t.outgoing.equals(false) &
                  (t.state.equals(PictureState.open) |
                      t.tell.isBiggerThanValue(PictureTell.nothing)),
            )
            ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
          .get();

  /// All received pictures of [chat].
  Future<List<PictureRow>> allOf(String chat) =>
      (_db.select(_db.pictures)..where(
            (t) => t.conversationId.equals(chat) & t.outgoing.equals(false),
          ))
          .get();

  /// The open received pictures of [chat], oldest first.
  Future<List<PictureRow>> openOf(String chat) async => [
    for (final row in await pending())
      if (row.conversationId == chat && row.state == PictureState.open) row,
  ];

  /// Ends [row] as [state]: key and pieces go.
  Future<void> finish(
    PictureRow row,
    int state, {
    required int tell,
    required int now,
  }) async {
    await update(
      row,
      PicturesCompanion(
        state: Value(state),
        key: const Value(null),
        tell: Value(tell),
        lastAt: Value(now),
        step: const Value(0),
      ),
    );
    await deletePieces(row.conversationId, row.id);
  }

  Future<void> addPiece(String chat, String id, Uint8List sealed, int now) =>
      _db
          .into(_db.storedPieces)
          .insert(
            StoredPiecesCompanion.insert(
              conversationId: chat,
              pictureId: id,
              sealed: sealed,
              receivedAt: now,
            ),
          );

  Future<List<StoredPiece>> pieces(String chat, String id) =>
      (_db.select(_db.storedPieces)
            ..where(
              (t) => t.conversationId.equals(chat) & t.pictureId.equals(id),
            )
            ..orderBy([(t) => OrderingTerm.asc(t.id)]))
          .get();

  Future<void> setIndex(int rowId, int index) =>
      (_db.update(_db.storedPieces)..where((t) => t.id.equals(rowId))).write(
        StoredPiecesCompanion(pieceIndex: Value(index)),
      );

  Future<void> deletePiece(int rowId) =>
      (_db.delete(_db.storedPieces)..where((t) => t.id.equals(rowId))).go();

  Future<void> deletePieces(String chat, String id) => (_db.delete(
    _db.storedPieces,
  )..where((t) => t.conversationId.equals(chat) & t.pictureId.equals(id))).go();

  /// The pieces waiting to be opened for a picture which is open.
  Future<List<(PictureRow, StoredPiece)>> unopened() async {
    final p = _db.storedPieces;
    final rows =
        await (_db.select(p).join([
                innerJoin(
                  _db.pictures,
                  _db.pictures.conversationId.equalsExp(p.conversationId) &
                      _db.pictures.id.equalsExp(p.pictureId) &
                      _db.pictures.outgoing.equals(false) &
                      _db.pictures.state.equals(PictureState.open),
                ),
              ])
              ..where(p.pieceIndex.isNull())
              ..orderBy([OrderingTerm.asc(p.id)]))
            .get();
    return [for (final r in rows) (r.readTable(_db.pictures), r.readTable(p))];
  }

  static const String _unknown =
      'NOT EXISTS (SELECT 1 FROM pictures p WHERE p.conversation_id = '
      'picture_pieces.conversation_id AND p.id = picture_pieces.picture_id '
      'AND p.outgoing = 0)';

  /// Drops the pieces of unknown pictures beyond the newest [perChat] of
  /// [chat] and [inAll].
  Future<void> boundUnknown(
    String chat, {
    required int perChat,
    required int inAll,
  }) async {
    Future<void> keep(String where, List<Object> args, int newest) =>
        _db.customUpdate(
          'DELETE FROM picture_pieces WHERE id IN (SELECT id FROM '
          'picture_pieces WHERE $where$_unknown ORDER BY id DESC '
          'LIMIT -1 OFFSET $newest)',
          variables: [for (final a in args) Variable(a)],
          updates: {_db.storedPieces},
        );
    await keep('conversation_id = ? AND ', [chat], perChat);
    await keep('', const [], inAll);
  }

  /// Drops the pieces of unknown pictures not received in [from]..[to].
  Future<void> dropUnknownOutside(int from, int to) => _db.customUpdate(
    'DELETE FROM picture_pieces WHERE (received_at < ? OR received_at > ?) '
    'AND $_unknown',
    variables: [Variable(from), Variable(to)],
    updates: {_db.storedPieces},
  );

  /// The own mailboxes of [chat] in use (hex).
  Future<Set<String>> ownMailboxes(String chat, DateTime now) async {
    final rows = await (_db.select(
      _db.outboundHandles,
    )..where((t) => t.conversationId.equals(chat))).get();
    return {
      for (final row in rows)
        if (row.expiresAt.isAfter(now) &&
            await _handles.firstOfRunningProtocol([row]) != null)
          row.ohId,
    };
  }

  /// Every picture whose file may be there: sent ones and complete ones.
  Future<List<PictureRow>> withFile() =>
      (_db.select(_db.pictures)..where(
            (t) =>
                t.outgoing.equals(true) | t.state.equals(PictureState.complete),
          ))
          .get();

  /// Deletes the rows of [chat] and returns what they were.
  Future<List<PictureRow>> deleteChat(String chat) async {
    final rows = await (_db.select(
      _db.pictures,
    )..where((t) => t.conversationId.equals(chat))).get();
    await (_db.delete(
      _db.pictures,
    )..where((t) => t.conversationId.equals(chat))).go();
    await (_db.delete(
      _db.storedPieces,
    )..where((t) => t.conversationId.equals(chat))).go();
    return rows;
  }

  static String hex(List<int> bytes) => HEX.encode(bytes);
}
