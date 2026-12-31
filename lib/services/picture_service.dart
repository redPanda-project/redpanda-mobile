import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/picture_repository.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/services/picture_files.dart';
import 'package:redpanda/services/picture_preparation.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// How far ahead of the own clock a stored time may lie before the clock
/// counts as set back.
const Duration _clockTolerance = Duration(minutes: 2);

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

/// A picture which is not sent.
enum PictureRejection { captionTooLong, tooLarge, noContact }

class PictureRejected implements Exception {
  const PictureRejected(this.reason);

  final PictureRejection reason;

  @override
  String toString() => 'PictureRejected(${reason.name})';
}

/// What is kept about a chat while the app runs.
class _Chat {
  /// The own mailboxes which said "nothing more", and when they were asked.
  final Map<String, int> drained = {};

  /// Up to when the waiting of a due question for the mailboxes is stored, on
  /// the monotonic clock; null while none waits or nothing is connected.
  Duration? waiting;

  /// Nothing is sent before this, after a report which did not go.
  Duration? notBefore;

  bool blocked = false;

  /// No piece goes before this, after one which did not; and the pause.
  Duration? resting;
  int rests = 0;
}

/// The pictures of the chats. Received: opens and joins the pieces, and tells
/// the contact what is missing or finished. Sent: deposits the pieces, and
/// again those the contact asks for. All of it follows from the tables, so a
/// restart just carries on.
class PictureService {
  PictureService(
    this._client,
    this._store,
    this._messages,
    this._outbox, {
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

  /// After this long without a repeated answer the pauses start anew.
  static const Duration answersForgotten = Duration(days: 7);

  /// How long a question waits for the mailboxes to be read empty.
  static const Duration drainedWait = Duration(minutes: 10);

  /// Repeated answers are spaced per chat: the pause before each, growing.
  static const List<Duration> answerGaps = [
    Duration(minutes: 5),
    Duration(hours: 1),
    Duration(hours: 6),
    Duration(days: 1),
  ];
  static const Duration givenUpAfter = Duration(days: 30);
  static const Duration unknownKept = Duration(days: 7);
  static const Duration retrySend = Duration(minutes: 1);
  static const Duration retryJoin = Duration(minutes: 1);
  static const int maxUnknownPerChat = 300;
  static const int maxUnknown = 1000;
  static const int maxOpen = 8;
  static const int maxSide = 2048;
  static const int maxCaptionBytes = 900;

  /// The pauses before a round which the contact asks for.
  static const List<Duration> roundPauses = [
    Duration(seconds: 30),
    Duration(minutes: 2),
    Duration(minutes: 10),
    Duration(hours: 1),
    Duration(hours: 6),
    Duration(days: 1),
  ];

  /// The silence before one piece goes unasked.
  static const List<Duration> nudgePauses = [
    Duration(minutes: 10),
    Duration(hours: 1),
    Duration(hours: 6),
    Duration(days: 1),
  ];
  static const List<Duration> restPauses = [
    Duration(minutes: 1),
    Duration(minutes: 5),
    Duration(minutes: 30),
  ];
  static const Duration pieceGap = Duration(milliseconds: 200);

  /// A picture takes at most this many times its pieces.
  static const int maxSendsPerPiece = 10;

  /// Pieces of a chat without progress; beyond, one for each report.
  static const int maxStalled = 300;

  final RedPandaClient _client;
  final PictureRepository _store;
  final MessageRepository _messages;
  final OutboxService _outbox;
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
  Duration _nextPiece = Duration.zero;

  /// The piece on its way, beside the passes: a send which hangs holds back
  /// nothing received.
  Future<void>? _sending;
  bool _connected = false;
  bool _queued = false;
  bool _disposed = false;
  Future<void> _pending = Future.value();

  /// Whether the timer runs.
  @visibleForTesting
  bool get hasTimer => _timer?.isActive ?? false;

  /// Completes once the piece on its way is through; null if none is.
  @visibleForTesting
  Future<void>? get sending => _sending;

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
      if (connected) {
        for (final c in _chats.values) {
          c.resting = null;
        }
        advance();
      } else {
        _timer?.cancel();
        _stopWaiting();
      }
    });
    advance();
  }

  /// Stores the waiting up to now; the ten minutes are a sum of connected
  /// time.
  void _stopWaiting() {
    final at = _elapsed();
    // A pass asked for from now on runs after this.
    _queued = false;
    _pending = _pending.then((_) async {
      try {
        for (final MapEntry(key: chat, value: c) in _chats.entries.toList()) {
          final since = c.waiting;
          c.waiting = null;
          if (since == null || at <= since) continue;
          await _store.transaction(() async {
            for (final row in await _store.openOf(chat)) {
              await _store.update(
                row,
                PicturesCompanion(
                  waited: Value(row.waited + (at - since).inMilliseconds),
                ),
              );
            }
          });
        }
      } catch (e) {
        debugPrint('PictureService: waiting (${e.runtimeType})');
      }
    });
  }

  Future<void> dispose() async {
    if (_connected) _stopWaiting();
    _disposed = true;
    _timer?.cancel();
    await _connection?.cancel();
    await _pending;
    await _sending;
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
        _timer?.cancel();
        if (_connected && !_disposed) {
          _timer = _createTimer(retryJoin, advance);
        }
      }
    });
  }

  // --- Sending ---------------------------------------------------------------

  /// Sends [jpeg] to the contact of [conversationId] and returns the id of the
  /// message row, or 0 if the chat was removed meanwhile. Throws
  /// [PictureRejected].
  Future<int> send(
    String conversationId,
    Uint8List jpeg,
    String caption, {
    String? replyTo,
  }) async {
    if (utf8.encode(caption).length > maxCaptionBytes) {
      throw const PictureRejected(PictureRejection.captionTooLong);
    }
    if (jpeg.isEmpty || jpeg.length > maxPictureBytes) {
      throw const PictureRejected(PictureRejection.tooLarge);
    }
    if (!await _store.isContact(conversationId)) {
      throw const PictureRejected(PictureRejection.noContact);
    }
    final pieceSize = picturePieceSize();
    final picture = ShownPicture(
      key: crypto.random.bytes(PictureLimits.keyLength),
      size: jpeg.length,
      sha256: crypto.digest.hash(jpeg),
      place: MailboxPieces(
        id: crypto.random.bytes(PictureLimits.idLength),
        count: (jpeg.length + pieceSize - 1) ~/ pieceSize,
        pieceSize: pieceSize,
      ),
    );
    final id = PictureRepository.hex(picture.place.id);
    final messageId = PictureRepository.hex(crypto.random.bytes(16));
    final name = PictureFiles.name(conversationId, id, outgoing: true);
    await files.write(name, jpeg);
    var rowId = 0;
    try {
      await _store.transaction(() async {
        rowId = await _messages.insertOutgoing(
          conversationId: conversationId,
          body: MessageBody(text: caption, picture: picture, replyTo: replyTo),
          messageId: messageId,
        );
        if (rowId == 0) return;
        final now = _nowMs;
        final count = picture.place.count;
        await _store.insert(
          PicturesCompanion.insert(
            conversationId: conversationId,
            id: id,
            outgoing: true,
            messageId: messageId,
            key: Value(picture.key),
            size: picture.size,
            pieceCount: count,
            pieceSize: pieceSize,
            sha256: picture.sha256,
            state: SendState.waiting,
            pieces: allPieces(count),
            lastAt: now,
            createdAt: now,
            fewest: Value(count),
          ),
        );
      });
    } catch (_) {
      await files.delete([name]);
      rethrow;
    }
    if (rowId == 0) {
      await files.delete([name]);
      return 0;
    }
    unawaited(
      _outbox.runPass().catchError(
        (Object e) => debugPrint('PictureService: send (${e.runtimeType})'),
      ),
    );
    return rowId;
  }

  /// Takes a report about the sent pictures, in the transaction of its batch,
  /// and returns what follows after the commit.
  Future<Future<void> Function()?> storeReport(
    PictureReportReceived update,
  ) async {
    final chat = update.conversationId;
    if (update.report.fault != null) return null;
    final confirmed = <String>[];
    await _store.transaction(() async {
      final seen = <String>{};
      // Beyond the bound of the chat a report lets one piece go.
      var one = true;
      for (final entry in update.report.pictures) {
        final id = PictureRepository.hex(entry.id);
        if (!seen.add(id)) continue;
        final row = await _store.outgoing(chat, id);
        if (row == null) continue;
        switch (entry.standing) {
          case PictureStanding.complete:
            if (row.state != SendState.complete) {
              await _end(row, SendState.complete);
              await _messages.restampPicture(chat, row.messageId);
              await _store.progress(chat);
            }
          case PictureStanding.refused:
            if (row.state != SendState.complete) {
              await _end(row, SendState.failed);
            }
          case PictureStanding.missing:
            if (!entry.fitsCount(row.pieceCount) ||
                !entry.missing.any((b) => b != 0)) {
              continue;
            }
            // Without a place nothing of the entry counts: a waiting one keeps
            // its turn, and the contact asks again.
            if (row.state == SendState.waiting ||
                row.state == SendState.expired) {
              final message = await _messages.getByNetworkId(
                chat,
                row.messageId,
              );
              if (message == null || !await _store.placeFree(message, _now())) {
                continue;
              }
            }
            if (await _round(row, entry.missing, one: one)) one = false;
        }
        confirmed.add(row.messageId);
      }
    });
    if (confirmed.isEmpty) return null;
    return () async {
      // A report is a receipt of its picture message.
      for (final messageId in confirmed) {
        // Only once: it lifts the bound on what is sent again, and a repeated
        // report proves nothing about newer encryptions.
        if (!await _messages.isUnconfirmed(chat, messageId)) continue;
        await _outbox.onChannelAck(
          ChannelAckUpdate(channelId: chat, messageIdHex: messageId),
        );
      }
      _chat(chat).resting = null;
      advance();
    };
  }

  /// The pieces the contact misses go again, if it is time; true if one was
  /// let go beyond the bound.
  Future<bool> _round(
    PictureRow row,
    Uint8List missing, {
    required bool one,
  }) async {
    // A report can also meet a picture which is in line again.
    if (row.state == SendState.complete || row.state == SendState.failed) {
      return false;
    }
    final now = _nowMs;
    var count = 0;
    for (var i = 0; i < row.pieceCount; i++) {
      if (hasPiece(missing, i)) count++;
    }
    var step = row.step;
    if (count < row.fewest) {
      step = 0;
      await _store.progress(row.conversationId);
    }
    final pause = roundPauses[min(step, roundPauses.length - 1)];
    final due =
        row.state == SendState.expired ||
        row.lastAt > now ||
        now - row.lastAt >= pause.inMilliseconds;
    final single =
        due && one && await _store.stalled(row.conversationId) >= maxStalled;
    await _store.update(
      row,
      PicturesCompanion(
        fewest: Value(min(row.fewest, count)),
        step: Value(due ? step + 1 : step),
        state: const Value(SendState.sending),
        createdAt: row.state == SendState.expired
            ? Value(now)
            : const Value.absent(),
        pieces: due
            ? Value(
                Uint8List.fromList([
                  for (var i = 0; i < missing.length; i++)
                    row.pieces[i] | missing[i],
                ]),
              )
            : const Value.absent(),
        turn: due ? Value(row.turn + 1) : const Value.absent(),
        lastAt: due ? Value(now) : const Value.absent(),
        nudges: due ? const Value(0) : const Value.absent(),
        single: due ? Value(single) : const Value.absent(),
      ),
    );
    return single;
  }

  /// Nothing more of [row] goes. The key stays unless it is complete: the
  /// message may be sent again.
  Future<void> _end(PictureRow row, int state) => _store.update(
    row,
    PicturesCompanion(
      state: Value(state),
      pieces: Value(Uint8List(row.pieces.length)),
      key: state == SendState.complete
          ? const Value(null)
          : const Value.absent(),
    ),
  );

  /// Fails [of], unless a report ended it meanwhile.
  Future<void> _abandon(PictureRow of) => _store.transaction(() async {
    final row = await _store.outgoing(of.conversationId, of.id);
    if (row?.state == SendState.sending) await _end(row!, SendState.failed);
  });

  /// Ends [row] without the contact: a message still waiting fails with it.
  Future<void> _fail(PictureRow row, Message message, int state) async {
    await _end(row, state);
    if (message.status == MessageStatus.pending) {
      await _messages.markFinal(message.id, 0);
    }
  }

  /// Starts the deposit of one piece if one is due.
  Future<void> _feed(void Function(Duration) wake) async {
    // The next pass follows the one on its way.
    if (_sending != null) return;
    for (final (row, message) in await _store.sentPictures([
      SendState.sending,
    ])) {
      if (message.status != MessageStatus.routed &&
          message.status != MessageStatus.delivered) {
        continue;
      }
      final c = _chat(row.conversationId);
      final resting = c.resting;
      if (resting != null && resting > _elapsed()) {
        wake(resting - _elapsed());
        continue;
      }
      var index = 0;
      while (index < row.pieceCount && !hasPiece(row.pieces, index)) {
        index++;
      }
      final nudge = index == row.pieceCount;
      if (nudge) {
        // Without the message the contact asks by itself once it is there.
        if (message.status != MessageStatus.delivered) continue;
        final now = _nowMs;
        final last = row.nudges == 0 ? row.lastAt : row.nudgedAt;
        final pause = nudgePauses[min(row.nudges, nudgePauses.length - 1)];
        final left = last + pause.inMilliseconds - now;
        if (last <= now && left > 0) {
          wake(Duration(milliseconds: left));
          continue;
        }
        index = row.nudges % row.pieceCount;
      } else if (row.sent >= maxSendsPerPiece * row.pieceCount ||
          row.pieceSize > picturePieceSize()) {
        await _store.transaction(() => _fail(row, message, SendState.failed));
        continue;
      } else if (!row.single &&
          await _store.stalled(row.conversationId) >= maxStalled) {
        await _store.update(
          row,
          PicturesCompanion(pieces: Value(Uint8List(row.pieces.length))),
        );
        wake(Duration.zero);
        continue;
      }
      if (_nextPiece > _elapsed()) {
        wake(_nextPiece - _elapsed());
        return;
      }
      _sending = _sendPiece(row, index, nudge: nudge);
      return;
    }
  }

  Future<void> _sendPiece(
    PictureRow row,
    int index, {
    required bool nudge,
  }) async {
    var gap = pieceGap;
    try {
      // Whatever the outbox would send now goes first.
      await _outbox.runPass();
      if (_connected && !_disposed) {
        await _deposit(row, index, nudge: nudge);
      }
    } catch (e) {
      debugPrint('PictureService: piece (${e.runtimeType})');
      gap = retryJoin;
    }
    _nextPiece = _elapsed() + gap;
    _sending = null;
    advance();
  }

  Future<void> _deposit(PictureRow of, int index, {required bool nudge}) async {
    final chat = of.conversationId;
    final row = await _store.outgoing(chat, of.id);
    if (row == null || row.state != SendState.sending) return;
    final file = await files.file(
      PictureFiles.name(chat, row.id, outgoing: true),
    );
    final bytes = await file.exists() ? await file.readAsBytes() : null;
    if (bytes == null || bytes.length != row.size) {
      await _abandon(row);
      return;
    }
    final picture = pictureOf(row);
    final sealed = await PicturePieces.seal(
      channelId: chat,
      picture: picture,
      index: index,
      bytes: PicturePieces.slice(picture, bytes, index),
    );
    final c = _chat(chat);
    try {
      await _client.sendPicturePiece(
        chat,
        sealed,
        turn: index + row.turn + row.nudges,
      );
    } catch (e) {
      if (e is DepositException && e.isBadRequest) {
        await _abandon(row);
        return;
      }
      // No way to the contact, or it may have been sent: it goes again.
      c.resting = _elapsed() + restPauses[min(c.rests, restPauses.length - 1)];
      c.rests++;
      debugPrint('PictureService: piece (${e.runtimeType})');
      return;
    }
    c.rests = 0;
    await _store.transaction(() async {
      // A report may have come meanwhile.
      final now = await _store.outgoing(chat, row.id);
      if (now == null || now.state != SendState.sending) return;
      if (nudge) {
        await _store.update(
          now,
          PicturesCompanion(
            nudges: Value(now.nudges + 1),
            nudgedAt: Value(_nowMs),
          ),
        );
        return;
      }
      final left = Uint8List.fromList(now.pieces);
      left[index >> 3] &= ~(1 << (index & 7));
      await _store.update(
        now,
        PicturesCompanion(
          pieces: Value(left),
          sent: Value(now.sent + 1),
          stalled: Value(now.stalled + 1),
          single: const Value(false),
        ),
      );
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
      // A piece of a picture sent from here is none of ours to read.
      if (row == null && await _store.outgoing(chat, id) != null) return;
      if (row != null && row.state != PictureState.open) {
        // The contact may not know yet that it is finished.
        if (row.tell == PictureTell.nothing) {
          await _store.update(
            row,
            const PicturesCompanion(tell: Value(PictureTell.again)),
          );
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

  /// The reference of the message [messageId] was stored. Of a picture which
  /// cannot be shown the row says why.
  Future<void> addReference(
    String chat,
    String messageId,
    PictureReference reference,
  ) => _store.transaction(() async {
    final bytes = switch (reference) {
      ShownPicture(:final place) => place.id,
      UnshownPicture(:final id) => id,
    };
    final id = bytes == null ? null : PictureRepository.hex(bytes);
    final known = id == null ? null : await _store.incoming(chat, id);
    final now = _nowMs;
    // Of a second reference with a known id the first one stays; only its own
    // pieces open for it. One which says something else is unusable.
    if (known != null &&
        reference is ShownPicture &&
        _sameAs(known, reference)) {
      return;
    }
    final shown = known == null && reference is ShownPicture ? reference : null;
    if (shown != null) await _makeRoom(chat, now);
    // Without an id of its own the row is named after the message.
    final own = known == null && id != null;
    final rowId = own ? id : '$_noId$messageId';
    if (own && shown == null) await _store.deletePieces(chat, rowId);
    await _store.insert(
      PicturesCompanion.insert(
        conversationId: chat,
        id: rowId,
        outgoing: false,
        messageId: messageId,
        key: Value(shown?.key),
        size: shown?.size ?? 0,
        pieceCount: shown?.place.count ?? 0,
        pieceSize: shown?.place.pieceSize ?? 0,
        sha256: shown?.sha256 ?? Uint8List(0),
        state: shown != null
            ? PictureState.open
            : reference is UnshownPicture &&
                  reference.fault == PictureFault.needsNewerApp
            ? PictureState.needsNewerApp
            : PictureState.unusable,
        pieces: Uint8List(PictureLimits.bitmapLength(shown?.place.count ?? 0)),
        lastAt: now,
        createdAt: now,
        tell: Value(
          own && shown == null ? PictureTell.finished : PictureTell.nothing,
        ),
      ),
    );
  });

  /// Before the id of a row which no piece and no report can name.
  static const String _noId = 'msg:';

  static bool _sameAs(PictureRow row, ShownPicture picture) =>
      row.size == picture.size &&
      row.pieceCount == picture.place.count &&
      row.pieceSize == picture.place.pieceSize &&
      listEquals(row.sha256, picture.sha256) &&
      (row.key == null || listEquals(row.key, picture.key));

  /// Gives up what is over the limit, those which lack pieces first, the
  /// oldest of them first.
  Future<void> _makeRoom(String chat, int now) async {
    final open = await _store.openOf(chat);
    final order = [
      ...open.where((r) => !_allThere(r)),
      ...open.where(_allThere),
    ];
    for (final row in order.take(max(0, open.length - maxOpen + 1))) {
      await _store.finish(
        row,
        PictureState.refused,
        tell: PictureTell.finished,
        now: now,
      );
    }
  }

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
      if (!row.id.startsWith(_noId))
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
    Duration? next;
    void wake(Duration wait) {
      if (next == null || wait < next!) next = wait;
    }

    // A failure holds back neither the other pictures nor the other chats.
    Future<void> guarded(Future<void> Function() action) async {
      try {
        await action();
      } catch (e) {
        debugPrint('PictureService: picture (${e.runtimeType})');
        wake(retryJoin);
      }
    }

    final unopened = <(String, String), (PictureRow, List<StoredPiece>)>{};
    for (final (row, piece) in await _store.unopened()) {
      (unopened[(row.conversationId, row.id)] ??= (row, [])).$2.add(piece);
    }
    for (final (row, pieces) in unopened.values) {
      await guarded(() => _open(row, pieces));
    }

    for (final row in await _store.pending()) {
      if (row.state != PictureState.open || !_allThere(row)) continue;
      final key = (row.conversationId, row.id);
      final failed = _unwritten[key];
      if (failed == null || failed.$1 <= _elapsed()) {
        await guarded(() => _join(row));
      }
      final again = _unwritten[key];
      if (again != null) wake(again.$1 - _elapsed());
    }

    if (_connected && !_disposed) await guarded(() => _feed(wake));

    if (_connected && !_disposed) {
      final chats = <String, List<PictureRow>>{};
      for (final row in await _store.pending()) {
        (chats[row.conversationId] ??= []).add(row);
      }
      for (final MapEntry(key: chat, value: rows) in chats.entries) {
        await guarded(() async {
          final wait = await _report(chat, rows);
          if (wait != null) wake(wait);
        });
      }
    }
    if (next == null || !_connected || _disposed) return;
    _timer = _createTimer(next!.isNegative ? Duration.zero : next!, advance);
  }

  /// What time alone changes, and the outbox.
  Future<void> _age() => _store.transaction(() async {
    final now = _nowMs;
    final ahead = now + _clockTolerance.inMilliseconds;
    for (final (row, message) in await _store.sentPictures([
      SendState.waiting,
      SendState.sending,
    ])) {
      if (isFinallyFailed(message, _now())) {
        await _end(row, SendState.failed);
      } else if (row.createdAt > ahead) {
        await _store.update(row, PicturesCompanion(createdAt: Value(now)));
      } else if (now - row.createdAt >= givenUpAfter.inMilliseconds) {
        await _fail(row, message, SendState.expired);
      } else if (row.state == SendState.waiting &&
          message.status == MessageStatus.delivered) {
        // Confirmed by an earlier try: the outbox, which gives out the
        // places, does not send this message any more.
        await _store.claim(message, _now());
      }
    }
    await _store.dropUnknownOutside(now - unknownKept.inMilliseconds, ahead);
    for (final row in await _store.pending()) {
      if (row.state != PictureState.open) continue;
      if (row.createdAt > ahead) {
        // The clock was set back: the 30 days start anew.
        await _store.update(row, PicturesCompanion(createdAt: Value(now)));
      } else if (now - row.createdAt >= givenUpAfter.inMilliseconds) {
        await _store.finish(
          row,
          PictureState.expired,
          tell: PictureTell.nothing,
          now: now,
        );
      }
    }
  });

  static bool _allThere(PictureRow row) {
    for (var i = 0; i < row.pieceCount; i++) {
      if (!hasPiece(row.pieces, i)) return false;
    }
    return true;
  }

  /// Notes the new pieces of one picture; anything else goes.
  Future<void> _open(PictureRow of, List<StoredPiece> pieces) async {
    final picture = pictureOf(of);
    final opened = [
      for (final piece in pieces)
        (
          piece.id,
          await PicturePieces.open(
            piece.sealed,
            channelId: of.conversationId,
            picture: picture,
          ),
        ),
    ];
    await _store.transaction(() async {
      final row = await _store.incoming(of.conversationId, of.id);
      if (row == null || row.state != PictureState.open) return;
      final bitmap = Uint8List.fromList(row.pieces);
      var fresh = false;
      for (final (rowId, piece) in opened) {
        final index = piece?.index;
        if (index == null || hasPiece(bitmap, index)) {
          await _store.deletePiece(rowId);
          continue;
        }
        await _store.setIndex(rowId, index);
        bitmap[index >> 3] |= 1 << (index & 7);
        fresh = true;
      }
      if (!fresh) return;
      await _store.update(
        row,
        PicturesCompanion(
          pieces: Value(bitmap),
          lastAt: Value(_nowMs),
          step: const Value(0),
          waited: const Value(0),
        ),
      );
      _chat(row.conversationId).waiting = null;
    });
  }

  /// Joins, checks and writes the picture. It is complete only once file and
  /// row are there.
  Future<void> _join(PictureRow row) async {
    final chat = row.conversationId;
    final picture = pictureOf(row);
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
          tell: PictureTell.finished,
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
        tell: PictureTell.finished,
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
        if (r.tell == PictureTell.finished) r,
    ];
    var repeated = [
      for (final r in rows)
        if (r.tell == PictureTell.again) r,
    ];
    var missing = [
      for (final r in rows)
        if (r.state == PictureState.open && !_allThere(r)) r,
    ];
    Duration? later;
    if (missing.isEmpty) {
      c.waiting = null;
    } else {
      final now = _nowMs;
      // Quiet since the newest deed; the freshest picture sets the pause.
      final last = missing.map((r) => r.lastAt).reduce(max);
      final step = missing.map((r) => r.step).reduce(min);
      final pause = pauses[min(step, pauses.length - 1)].inMilliseconds;
      var due = last + pause;
      if (last > now) due = 0;
      var waited = missing.map((r) => r.waited).reduce(max);
      if (due > now) {
        later = Duration(milliseconds: due - now);
        c.waiting = null;
        if (waited > 0) await _setWaited(missing, 0);
        missing = const [];
      } else {
        final own = await _store.ownMailboxes(chat, _now());
        final empty =
            own.isNotEmpty &&
            own.every((id) {
              final asked = c.drained[id];
              return asked != null && asked >= due && asked <= now;
            });
        final at = _elapsed();
        final since = c.waiting;
        if (since != null && at > since) {
          waited += (at - since).inMilliseconds;
          await _setWaited(missing, waited);
        }
        c.waiting = at;
        final left = drainedWait - Duration(milliseconds: waited);
        if (!empty && left > Duration.zero) {
          later = left;
          missing = const [];
        }
      }
    }
    if (finished.isEmpty && repeated.isEmpty && missing.isEmpty) return later;
    final wait = c.notBefore;
    if (wait != null && wait > _elapsed()) return wait - _elapsed();
    c.notBefore = null;

    final written = <(PictureRow, PicturesCompanion, PicturesCompanion)>[];
    var asked = <PictureRow>[];
    var turn = 0;
    await _store.transaction(() async {
      if (!await _store.isContact(chat)) return;
      // Reports end where signs end, before the texts do.
      final bound = await _messages.resendBound(chat, ['']);
      if (bound.isStopped('')) return;
      final now = _nowMs;
      final all = await _store.allOf(chat);
      var level = 0;
      if (repeated.isNotEmpty) {
        var last = 0;
        for (final row in all) {
          // Rows dated ahead do not count.
          if (row.state == PictureState.open || row.lastAt > now) continue;
          // Only a repeated answer gives a finished row a step.
          final answered =
              row.step > 0 &&
              now - row.lastAt < answersForgotten.inMilliseconds;
          if (answered) level = max(level, row.step);
          // What is to be answered now has just finished, perhaps.
          if (answered || row.tell == PictureTell.again) {
            last = max(last, row.lastAt);
          }
        }
        final gap = answerGaps[min(level, answerGaps.length - 1)];
        final since = now - last;
        // Over the bound only first reports go.
        if (bound.isOver('') || since < gap.inMilliseconds) {
          await _dropAnswers(repeated);
          repeated = const [];
        }
      }
      final due = [...finished, ...repeated, ...missing];
      asked = due.take(PictureLimits.maxReportEntries).toList();
      // What does not fit is not kept for a report of its own.
      await _dropAnswers([
        for (final row in repeated)
          if (!asked.contains(row)) row,
      ]);
      if (asked.isEmpty) return;
      turn = all.map((r) => r.turn).reduce(max);
      for (final row in asked) {
        final step = row.state == PictureState.open
            ? row.step + 1
            : row.tell == PictureTell.again
            ? level + 1
            : row.step;
        final after = PicturesCompanion(
          tell: const Value(PictureTell.nothing),
          lastAt: Value(now),
          step: Value(step),
          waited: const Value(0),
          turn: Value(turn + 1),
        );
        // The turn only rises.
        final before = PicturesCompanion(
          tell: Value(row.tell),
          lastAt: Value(row.lastAt),
          step: Value(row.step),
          // As stored now: the waiting may have grown since [rows] was read.
          waited: Value(all.firstWhere((r) => r.id == row.id).waited),
        );
        await _store.update(row, after);
        written.add((row, before, after));
      }
      await _messages.noteResend(chat, ['']);
    });
    if (written.isEmpty) return later;
    c.waiting = null;
    final report = PictureReport([for (final row in asked) _status(row)]);
    unawaited(_transmit(chat, c, report, turn, written));
    // Another pass sets the time of the next one.
    advance();
    return later;
  }

  Future<void> _setWaited(List<PictureRow> rows, int waited) =>
      _store.transaction(() async {
        for (final row in rows) {
          await _store.update(row, PicturesCompanion(waited: Value(waited)));
        }
      });

  Future<void> _dropAnswers(List<PictureRow> rows) async {
    for (final row in rows) {
      await _store.update(
        row,
        const PicturesCompanion(tell: Value(PictureTell.nothing)),
      );
    }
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
      id: Uint8List.fromList(HEX.decode(row.id)),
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
    ref.watch(outboxServiceProvider),
  );
  ref.onDispose(() => unawaited(service.dispose()));
  return service;
});
