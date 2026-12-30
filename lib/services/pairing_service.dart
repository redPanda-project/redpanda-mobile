import 'dart:async';

import 'package:drift/drift.dart' show SimpleSelectStatement, Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/pairing_record.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// What the comparison of words of one chat shows.
sealed class PairingView {
  const PairingView();
}

/// The chat cannot be compared.
class PairingNone extends PairingView {
  const PairingNone();
}

class PairingWaiting extends PairingView {
  const PairingWaiting();
}

/// The comparison has failed for good.
class PairingFailed extends PairingView {
  const PairingFailed();
}

class PairingWords extends PairingView {
  final List<String> words;

  /// 16 bytes which decide the colours and shape of the light.
  final Uint8List light;

  /// The user has said that the words are the same.
  final bool compared;

  const PairingWords(this.words, this.light, {required this.compared});

  @override
  bool operator ==(Object other) =>
      other is PairingWords &&
      compared == other.compared &&
      listEquals(words, other.words) &&
      listEquals(light, other.light);

  @override
  int get hashCode => Object.hash(Object.hashAll(words), compared);
}

/// Runs the comparison of words after pairing. The only one to write
/// `Channels.pairing` of an existing row.
///
/// Every step reads the row, takes the binding from the ratchet as it is
/// stored, and writes the new state in one transaction; what the state allows
/// is sent after that, and nobody waits for the network. A chat without the
/// column is never touched.
class PairingService {
  final AppDatabase _db;
  final MessageRepository _messages;
  final RedPandaClient _client;
  final OutboxService _outbox;
  final DateTime Function() _now;

  PairingService(
    this._db,
    this._messages,
    this._client,
    this._outbox, {
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// How often it is looked for repeats that are due.
  static const Duration checkInterval = pairingMinGap;

  Timer? _timer;
  StreamSubscription<ConnectionStatus>? _connectionSub;
  bool _stopped = false;
  final Set<Future<void>> _sending = {};

  /// The sends on their way.
  @visibleForTesting
  Future<void> get settled => Future.wait(_sending.toList());

  void start() {
    _stopped = false;
    _timer ??= Timer.periodic(checkInterval, (_) => unawaited(_tickLogged()));
    _connectionSub ??= _client.connectionStatus.listen((status) {
      if (status == ConnectionStatus.connected) unawaited(_tickLogged());
    });
  }

  void stop() {
    _stopped = true;
    _timer?.cancel();
    _timer = null;
    unawaited(_connectionSub?.cancel());
    _connectionSub = null;
  }

  Stream<PairingView> watch(String conversationId) =>
      _row(conversationId).watchSingleOrNull().map(_view).distinct();

  /// The user has compared the words and they are the same.
  Future<void> confirmCompared(String conversationId) =>
      _db.transaction(() async {
        final record = _record(await _row(conversationId).getSingleOrNull());
        if (record == null || record.state.result == null) return;
        await _write(
          conversationId,
          PairingRecord(
            state: record.state,
            sends: record.sends,
            sentAt: record.sentAt,
            compared: true,
          ),
        );
      });

  /// The ratchet of the chat was stored.
  Future<void> onRatchetState(String conversationId) =>
      _advance(conversationId);

  /// A message of the comparison arrived.
  Future<void> onReceived(PairingReceived update) => _advance(
    update.channelId,
    message: PairingMessage.of(update.commit, update.nonce),
    signOfLife: true,
  );

  /// The contact was heard from.
  Future<void> onSignOfLife(String conversationId) =>
      _advance(conversationId, signOfLife: true);

  /// Something a send needs may be there now: sends what is due.
  Future<void> nudge(String conversationId) =>
      _advance(conversationId, repeat: true);

  /// Sends every repeat which is due.
  Future<void> tick() async {
    final rows = await (_db.select(
      _db.channels,
    )..where((t) => t.pairing.isNotNull())).get();
    for (final row in rows) {
      if (_record(row)?.state.unfinished ?? false) {
        await nudge(row.conversationId);
      }
    }
  }

  Future<void> _tickLogged() async {
    try {
      await tick();
    } catch (e) {
      debugPrint('PairingService: check failed (${e.runtimeType})');
    }
  }

  /// Whether the stored ratchet of [row] can be read.
  bool isReadable(ChannelRow row) {
    final stored = row.ratchetState;
    if (stored == null) return true;
    try {
      RatchetSession.fromJson(stored);
      return true;
    } on FormatException {
      return false;
    }
  }

  /// The comparison of a chat whose ratchet cannot be read has failed: the
  /// client goes on with a random key, which never gets a binding.
  Future<void> failUnreadable(String conversationId) =>
      _db.transaction(() async {
        final record = _record(await _row(conversationId).getSingleOrNull());
        if (record == null || record.state.failed) return;
        await _write(
          conversationId,
          PairingRecord(
            state: record.state.fail(),
            sends: record.sends,
            sentAt: record.sentAt,
          ),
        );
      });

  Future<void> _advance(
    String conversationId, {
    PairingMessage? message,
    bool signOfLife = false,
    bool repeat = false,
  }) async {
    var wordsAppeared = false;
    PairingRecord? before;
    PairingRecord? sending;
    await _db.transaction(() async {
      final row = await _row(conversationId).getSingleOrNull();
      final record = _record(row);
      if (record == null) return;
      final binding = RatchetSession.bindingOf(row!.ratchetState);
      final step = message == null
          ? record.state.observe(binding)
          : record.state.receive(message, binding);
      final state = step.state;
      final now = _now();
      final send =
          state.outgoing != null &&
          (step.reply ||
              (signOfLife || repeat) &&
                  state.unfinished &&
                  pairingSendDue(
                    sends: record.sends,
                    sentAt: record.sentAt,
                    now: now,
                    signOfLife: signOfLife,
                  ));
      if (!send && state.toJson() == record.state.toJson()) return;
      final next = PairingRecord(
        state: state,
        sends: record.sends + (send ? 1 : 0),
        sentAt: send ? now : record.sentAt,
        compared: record.compared && !state.failed,
      );
      await _write(conversationId, next);
      if (record.state.result == null && state.result != null) {
        // What the contact may have dropped with the opening keys.
        await _messages.requeueUnconfirmed(conversationId);
        wordsAppeared = true;
      }
      if (send) {
        before = record;
        sending = next;
      }
    });
    if (wordsAppeared) {
      unawaited(
        _outbox.runPass().catchError(
          (Object e) =>
              debugPrint('PairingService: send pass failed (${e.runtimeType})'),
        ),
      );
    }
    if (sending != null && !_stopped) {
      late final Future<void> send;
      send = _send(
        conversationId,
        before!,
        sending!,
      ).whenComplete(() => _sending.remove(send));
      _sending.add(send);
    }
  }

  /// [sent] is stored already, so that the count is never too low.
  Future<void> _send(
    String conversationId,
    PairingRecord before,
    PairingRecord sent,
  ) async {
    final message = sent.state.outgoing!;
    try {
      await _client.sendPairing(
        conversationId,
        commit: message.commit,
        nonce: message.nonce,
      );
    } catch (e) {
      debugPrint('PairingService: not sent (${e.runtimeType})');
      if (e is PairingSendException && !e.encrypted && !_stopped) {
        try {
          await _takeBack(conversationId, before, sent);
        } catch (e) {
          debugPrint('PairingService: count not reset (${e.runtimeType})');
        }
      }
    }
  }

  /// Nothing was encrypted for [sent]: it does not count, and is due again.
  Future<void> _takeBack(
    String conversationId,
    PairingRecord before,
    PairingRecord sent,
  ) => _db.transaction(() async {
    final record = _record(await _row(conversationId).getSingleOrNull());
    // not when something else was sent since, or the chat is a new one
    if (record == null ||
        record.sends != sent.sends ||
        record.sentAt?.millisecondsSinceEpoch !=
            sent.sentAt?.millisecondsSinceEpoch) {
      return;
    }
    await _write(
      conversationId,
      PairingRecord(
        state: record.state,
        sends: before.sends,
        sentAt: before.sentAt,
        compared: record.compared,
      ),
    );
  });

  _RowQuery _row(String conversationId) =>
      _db.select(_db.channels)
        ..where((t) => t.conversationId.equals(conversationId));

  Future<void> _write(String conversationId, PairingRecord record) =>
      (_db.update(_db.channels)
            ..where((t) => t.conversationId.equals(conversationId)))
          .write(ChannelsCompanion(pairing: Value(record.toColumn())));

  static PairingRecord? _record(ChannelRow? row) {
    final column = row?.pairing;
    if (column == null) return null;
    try {
      return PairingRecord.fromColumn(column);
    } on FormatException {
      return null;
    }
  }

  static PairingView _view(ChannelRow? row) {
    if (row?.pairing == null) return const PairingNone();
    final record = _record(row);
    if (record == null || record.state.failed) return const PairingFailed();
    final result = record.state.result;
    return result == null
        ? const PairingWaiting()
        : PairingWords(result.words, result.light, compared: record.compared);
  }
}

typedef _RowQuery = SimpleSelectStatement<$ChannelsTable, ChannelRow>;

final pairingServiceProvider = Provider<PairingService>((ref) {
  final service = PairingService(
    ref.watch(dbProvider),
    ref.watch(messageRepositoryProvider),
    ref.watch(redPandaClientProvider),
    ref.watch(outboxServiceProvider),
  );
  ref.onDispose(service.stop);
  return service;
});
