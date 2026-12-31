import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/resend_plan.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/picture_repository.dart';
import 'package:redpanda/services/picture_files.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// Width and height of an encoded picture, read without decoding it; null if
/// it is none.
Future<(int, int)?> encodedSize(Uint8List bytes) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? image;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    image = await ui.ImageDescriptor.encoded(buffer);
    return (image.width, image.height);
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
    buffer?.dispose();
  }
}

/// What is kept about a chat while the app runs.
class _Chat {
  /// The own mailboxes which said "nothing more", and when they were asked.
  final Map<String, int> drained = {};

  /// Since when a question only waits for the mailboxes, on the monotonic
  /// clock.
  Duration? waiting;

  /// Nothing is sent before this, after a report which did not go.
  Duration? notBefore;

  /// Which mailbox of the contact the next report takes.
  int turn = 0;
  bool blocked = false;
}

/// The receiving side of the pictures: opens and joins the pieces, and tells
/// the contact what is missing or finished. All of it follows from the tables,
/// so a restart just carries on.
class PictureService {
  PictureService(
    this._client,
    this._store,
    this._messages, {
    PictureFiles? files,
    DateTime Function()? now,
    Duration Function()? elapsed,
    Timer Function(Duration, void Function())? createTimer,
    Future<(int, int)?> Function(Uint8List)? sizeOf,
  }) : files = files ?? PictureFiles(keep: () => fileNames(_store)),
       _now = now ?? DateTime.now,
       _elapsed = elapsed ?? _stopwatch(),
       _createTimer = createTimer ?? Timer.new,
       _sizeOf = sizeOf ?? encodedSize;

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  static Future<List<String>> fileNames(PictureRepository store) async => [
    for (final row in await store.withFile())
      PictureFiles.name(row.conversationId, row.id, outgoing: row.outgoing),
  ];

  /// The pauses before a question, from the last new piece or question on.
  static const List<Duration> pauses = [
    Duration(seconds: 45),
    Duration(minutes: 2),
    Duration(minutes: 10),
    Duration(hours: 1),
    Duration(hours: 6),
    Duration(days: 1),
  ];

  /// How long a question waits for the mailboxes to be read empty.
  static const Duration drainedWait = Duration(minutes: 10);

  /// Between two answers to pieces of a finished picture.
  static const Duration answerGap = Duration(minutes: 5);
  static const Duration givenUpAfter = Duration(days: 30);
  static const Duration unknownKept = Duration(days: 7);
  static const Duration retrySend = Duration(minutes: 1);
  static const Duration retryJoin = Duration(minutes: 1);
  static const int maxUnknownPerChat = 300;
  static const int maxUnknown = 1000;
  static const int maxOpen = 8;
  static const int maxSide = 2048;

  final RedPandaClient _client;
  final PictureRepository _store;
  final MessageRepository _messages;
  final PictureFiles files;
  final DateTime Function() _now;
  final Duration Function() _elapsed;
  final Timer Function(Duration, void Function()) _createTimer;
  final Future<(int, int)?> Function(Uint8List) _sizeOf;

  final Map<String, _Chat> _chats = {};

  /// Pictures whose file could not be written: when again, and the pause.
  final Map<(String, String), (Duration, Duration)> _unwritten = {};
  StreamSubscription<ConnectionStatus>? _connection;
  Timer? _timer;
  bool _connected = false;
  bool _queued = false;
  bool _disposed = false;
  Future<void> _pending = Future.value();

  /// Whether the timer runs.
  @visibleForTesting
  bool get hasTimer => _timer?.isActive ?? false;

  /// Completes once what was asked of the service so far is done.
  @visibleForTesting
  Future<void> get idle async {
    Future<void> last;
    do {
      last = _pending;
      await last;
    } while (!identical(last, _pending));
  }

  _Chat _chat(String id) => _chats[id] ??= _Chat();

  int get _nowMs => _now().millisecondsSinceEpoch;

  void start() {
    _connection ??= _client.connectionStatus.listen((status) {
      final connected = status == ConnectionStatus.connected;
      if (connected == _connected) return;
      _connected = connected;
      // The ten minutes are ten minutes of connection.
      for (final chat in _chats.values) {
        chat.waiting = null;
      }
      if (connected) {
        advance();
      } else {
        _timer?.cancel();
      }
    });
    advance();
  }

  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    await _connection?.cancel();
    await _pending;
    _timer?.cancel();
  }

  /// Does what is due, one pass after the other.
  void advance() {
    if (_queued || _disposed) return;
    _queued = true;
    _pending = _pending.then((_) async {
      _queued = false;
      if (_disposed) return;
      try {
        await _pass();
      } catch (e) {
        debugPrint('PictureService: pass (${e.runtimeType})');
      }
    });
  }

  // --- What is received, in the transaction of its batch ---------------------

  /// Keeps the piece and returns what follows after the commit.
  Future<Future<void> Function()?> store(PicturePieceReceived update) async {
    final chat = update.conversationId;
    final idBytes = PicturePieces.idOf(update.bytes);
    if (idBytes == null) return null;
    final id = PictureRepository.hex(idBytes);
    var kept = false;
    await _store.transaction(() async {
      if (!await _store.isContact(chat)) return;
      final now = _nowMs;
      final row = await _store.incoming(chat, id);
      if (row != null && row.state != PictureState.open) {
        // The contact does not know yet that it is finished.
        final since = now - row.lastAt;
        if (!row.tell && (since < 0 || since >= answerGap.inMilliseconds)) {
          await _store.update(row, const PicturesCompanion(tell: Value(true)));
          kept = true;
        }
        return;
      }
      await _store.addPiece(chat, id, update.bytes, now);
      kept = true;
      if (row == null) {
        await _store.boundUnknown(
          chat,
          perChat: maxUnknownPerChat,
          inAll: maxUnknown,
        );
      }
    });
    return kept ? () async => advance() : null;
  }

  /// The reference of the message [messageId] was stored.
  Future<void> addReference(
    String chat,
    String messageId,
    ShownPicture picture,
  ) => _store.transaction(() async {
    final id = PictureRepository.hex(picture.place.id);
    // Of a second reference with a known id the first one stays; only its own
    // pieces open for it.
    if (await _store.incoming(chat, id) != null) return;
    final now = _nowMs;
    final open = await _store.openOf(chat);
    for (final oldest in open.take(max(0, open.length - maxOpen + 1))) {
      await _store.finish(oldest, PictureState.refused, tell: true, now: now);
    }
    await _store.insert(
      PicturesCompanion.insert(
        conversationId: chat,
        id: id,
        outgoing: false,
        messageId: messageId,
        key: Value(picture.key),
        size: picture.size,
        pieceCount: picture.place.count,
        pieceSize: picture.place.pieceSize,
        sha256: picture.sha256,
        state: PictureState.open,
        pieces: Uint8List(PictureLimits.bitmapLength(picture.place.count)),
        lastAt: now,
        createdAt: now,
      ),
    );
  });

  void drained(MailboxDrained update) {
    _chat(update.conversationId).drained[PictureRepository.hex(update.ohId)] =
        update.askedAtMs;
    advance();
  }

  // --- A removed contact -----------------------------------------------------

  /// Deletes the rows of [chat], in the transaction which removes it, and
  /// returns the names of their files.
  Future<List<String>> deleteChat(String chat) async => [
    for (final row in await _store.deleteChat(chat))
      PictureFiles.name(chat, row.id, outgoing: row.outgoing),
  ];

  /// After that transaction.
  Future<void> forget(String chat, List<String> names) async {
    _chats.remove(chat);
    _unwritten.removeWhere((key, _) => key.$1 == chat);
    try {
      await files.delete(names);
    } catch (e) {
      // The clean-up of the next start takes them.
      debugPrint('PictureService: files of a chat (${e.runtimeType})');
    }
    advance();
  }

  // --- The pass --------------------------------------------------------------

  Future<void> _pass() async {
    _timer?.cancel();
    await files.cleanUp();
    await _age();
    for (final (row, piece) in await _store.unopened()) {
      await _open(row, piece);
    }
    Duration? next;
    void wake(Duration wait) {
      if (next == null || wait < next!) next = wait;
    }

    for (final row in await _store.pending()) {
      if (row.state != PictureState.open || !_allThere(row)) continue;
      final key = (row.conversationId, row.id);
      final failed = _unwritten[key];
      if (failed == null || failed.$1 <= _elapsed()) await _join(row);
      final again = _unwritten[key];
      if (again != null) wake(again.$1 - _elapsed());
    }

    if (!_connected || _disposed) return;
    final chats = <String, List<PictureRow>>{};
    for (final row in await _store.pending()) {
      (chats[row.conversationId] ??= []).add(row);
    }
    for (final MapEntry(key: chat, value: rows) in chats.entries) {
      final wait = await _report(chat, rows);
      if (wait != null) wake(wait);
    }
    if (next == null || !_connected || _disposed) return;
    _timer = _createTimer(next!.isNegative ? Duration.zero : next!, advance);
  }

  /// What time alone changes.
  Future<void> _age() => _store.transaction(() async {
    final now = _nowMs;
    final ahead = now + clockTolerance.inMilliseconds;
    await _store.dropUnknownOutside(now - unknownKept.inMilliseconds, ahead);
    for (final row in await _store.pending()) {
      if (row.state != PictureState.open) continue;
      if (row.createdAt > ahead) {
        // The clock was set back: the 30 days start anew.
        await _store.update(row, PicturesCompanion(createdAt: Value(now)));
      } else if (now - row.createdAt >= givenUpAfter.inMilliseconds) {
        await _store.finish(row, PictureState.expired, tell: false, now: now);
      }
    }
  });

  static Uint8List _id(PictureRow row) => Uint8List.fromList([
    for (var i = 0; i < row.id.length; i += 2)
      int.parse(row.id.substring(i, i + 2), radix: 16),
  ]);

  static ShownPicture _picture(PictureRow row) => ShownPicture(
    key: row.key!,
    size: row.size,
    sha256: row.sha256,
    place: MailboxPieces(
      id: _id(row),
      count: row.pieceCount,
      pieceSize: row.pieceSize,
    ),
  );

  static bool _allThere(PictureRow row) {
    for (var i = 0; i < row.pieceCount; i++) {
      if (!hasPiece(row.pieces, i)) return false;
    }
    return true;
  }

  /// A new piece is noted; anything else goes.
  Future<void> _open(PictureRow of, StoredPiece piece) async {
    final opened = await PicturePieces.open(
      piece.sealed,
      channelId: of.conversationId,
      picture: _picture(of),
    );
    await _store.transaction(() async {
      final row = await _store.incoming(of.conversationId, of.id);
      if (row == null || row.state != PictureState.open) return;
      final index = opened?.index;
      if (index == null || hasPiece(row.pieces, index)) {
        return _store.deletePiece(piece.id);
      }
      await _store.setIndex(piece.id, index);
      await _store.update(
        row,
        PicturesCompanion(
          pieces: Value(
            Uint8List.fromList(row.pieces)..[index >> 3] |= 1 << (index & 7),
          ),
          lastAt: Value(_nowMs),
          step: const Value(0),
        ),
      );
      _chat(row.conversationId).waiting = null;
    });
  }

  /// Joins, checks and writes the picture. It is complete only once file and
  /// row are there.
  Future<void> _join(PictureRow row) async {
    final chat = row.conversationId;
    final picture = _picture(row);
    final parts = <int, Uint8List>{};
    for (final piece in await _store.pieces(chat, row.id)) {
      if (piece.pieceIndex == null) continue;
      final opened = await PicturePieces.open(
        piece.sealed,
        channelId: chat,
        picture: picture,
      );
      if (opened != null) parts[opened.index] = opened.bytes;
    }
    final bytes = PicturePieces.join(picture, parts);
    if (bytes == null || !await _isPicture(bytes)) {
      // Each piece was checked by itself: asking again would bring the same.
      await _store.transaction(() async {
        final still = await _store.incoming(chat, row.id);
        if (still?.state != PictureState.open) return;
        await _store.finish(
          still!,
          PictureState.refused,
          tell: true,
          now: _nowMs,
        );
      });
      return;
    }
    final name = PictureFiles.name(chat, row.id, outgoing: false);
    final key = (chat, row.id);
    try {
      await files.write(name, bytes);
    } catch (e) {
      // The pieces stay.
      final pause = _unwritten[key]?.$2 ?? retryJoin;
      final doubled = pause * 2;
      _unwritten[key] = (
        _elapsed() + pause,
        doubled < const Duration(hours: 1) ? doubled : const Duration(hours: 1),
      );
      debugPrint('PictureService: file not written (${e.runtimeType})');
      return;
    }
    _unwritten.remove(key);
    var gone = false;
    await _store.transaction(() async {
      final still = await _store.incoming(chat, row.id);
      if (still?.state != PictureState.open) {
        gone = still?.state != PictureState.complete;
        return;
      }
      await _store.finish(
        still!,
        PictureState.complete,
        tell: true,
        now: _nowMs,
      );
    });
    if (gone) await files.delete([name]);
  }

  Future<bool> _isPicture(Uint8List bytes) async {
    if (bytes.length < 3 ||
        bytes[0] != 0xff ||
        bytes[1] != 0xd8 ||
        bytes[2] != 0xff) {
      return false;
    }
    final size = await _sizeOf(bytes);
    return size != null && size.$1 <= maxSide && size.$2 <= maxSide;
  }

  /// Sends the report of [chat] if one is due; returns when to look again.
  Future<Duration?> _report(String chat, List<PictureRow> rows) async {
    final c = _chat(chat);
    if (c.blocked) return null;
    final finished = [
      for (final r in rows)
        if (r.tell) r,
    ];
    var missing = [
      for (final r in rows)
        if (r.state == PictureState.open && !_allThere(r)) r,
    ];
    Duration? later;
    if (missing.isNotEmpty) {
      final now = _nowMs;
      // Quiet since the newest deed; the freshest picture sets the pause.
      final last = missing.map((r) => r.lastAt).reduce(max);
      final step = missing.map((r) => r.step).reduce(min);
      final pause = pauses[min(step, pauses.length - 1)].inMilliseconds;
      var due = last + pause;
      if (last > now) due = 0;
      if (due > now) {
        later = Duration(milliseconds: due - now);
        c.waiting = null;
        missing = const [];
      } else {
        final own = await _store.ownMailboxes(chat, _now());
        final empty =
            own.isNotEmpty &&
            own.every((id) {
              final asked = c.drained[id];
              return asked != null && asked >= due && asked <= now;
            });
        final since = c.waiting ??= _elapsed();
        if (!empty && _elapsed() - since < drainedWait) {
          later = since + drainedWait - _elapsed();
          missing = const [];
        }
      }
    } else {
      c.waiting = null;
    }
    if (finished.isEmpty && missing.isEmpty) return later;
    final wait = c.notBefore;
    if (wait != null && wait > _elapsed()) return wait - _elapsed();
    c.notBefore = null;

    final asked = [
      ...finished,
      ...missing,
    ].take(PictureLimits.maxReportEntries).toList();
    final written = <(PictureRow, PicturesCompanion, PicturesCompanion)>[];
    var counted = false;
    await _store.transaction(() async {
      if (!await _store.isContact(chat)) return;
      // Reports end where signs end, before the texts do.
      if ((await _messages.resendBound(chat, [''])).isStopped('')) return;
      final now = _nowMs;
      for (final row in asked) {
        final done = row.state != PictureState.open;
        final after = PicturesCompanion(
          tell: const Value(false),
          lastAt: Value(now),
          step: Value(done ? row.step : row.step + 1),
        );
        final before = PicturesCompanion(
          tell: Value(row.tell),
          lastAt: Value(row.lastAt),
          step: Value(row.step),
        );
        await _store.update(row, after);
        written.add((row, before, after));
      }
      await _messages.noteResend(chat, ['']);
      counted = true;
    });
    if (!counted) return later;
    c.waiting = null;
    final report = PictureReport([for (final row in asked) _status(row)]);
    unawaited(_transmit(chat, c, report, c.turn++, written));
    // Another pass sets the time of the next one.
    advance();
    return later;
  }

  static PictureStatus _status(PictureRow row) {
    final missing = Uint8List(PictureLimits.bitmapLength(row.pieceCount));
    final open = row.state == PictureState.open;
    if (open) {
      for (var i = 0; i < row.pieceCount; i++) {
        if (!hasPiece(row.pieces, i)) missing[i >> 3] |= 1 << (i & 7);
      }
    }
    return PictureStatus(
      id: _id(row),
      standing: open
          ? PictureStanding.missing
          : row.state == PictureState.complete
          ? PictureStanding.complete
          : PictureStanding.refused,
      missing: open ? missing : null,
    );
  }

  Future<void> _transmit(
    String chat,
    _Chat c,
    PictureReport report,
    int turn,
    List<(PictureRow, PicturesCompanion, PicturesCompanion)> written,
  ) async {
    try {
      await _client.sendPictureReport(chat, report, turn: turn);
    } on PictureReportSendException catch (e) {
      if (e.encrypted) return;
      // Nothing left the device: neither counted nor done.
      c.blocked = c.blocked || e.blocked;
      c.notBefore = _elapsed() + retrySend;
      _pending = _pending.then((_) async {
        try {
          await _store.transaction(() async {
            for (final (row, before, after) in written) {
              final now = await _store.incoming(chat, row.id);
              // Unless something new happened meanwhile.
              if (now != null &&
                  now.lastAt == after.lastAt.value &&
                  now.step == after.step.value) {
                await _store.update(row, before);
              }
            }
            await _messages.takeBackResend(chat, ['']);
          });
        } catch (e) {
          debugPrint('PictureService: report (${e.runtimeType})');
        }
      });
      advance();
    } catch (e) {
      // It may have been encrypted: it stays counted.
      debugPrint('PictureService: report (${e.runtimeType})');
    }
  }
}

final pictureServiceProvider = Provider<PictureService>((ref) {
  final service = PictureService(
    ref.watch(redPandaClientProvider),
    PictureRepository(ref.watch(dbProvider)),
    ref.watch(messageRepositoryProvider),
  );
  ref.onDispose(() => unawaited(service.dispose()));
  return service;
});
