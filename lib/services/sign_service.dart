import 'dart:async';
import 'dart:math';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/sign_repository.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/services/sign_settings.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// What the header of a chat may show about the contact.
typedef ContactPresence = ({bool online, DateTime? lastOnline});

/// The two switches of the settings.
typedef SignSwitches = ({bool readReceipts, bool showOnline});

/// What is due for one contact, on the monotonic clock. Nothing of it is kept
/// across a restart.
class _Contact {
  bool shown = false;
  bool blocked = false;

  /// Asking: the next question, the last one, whether it is still open, how
  /// many stayed open in a row, and whether that ended the asking.
  Duration? askAt;
  Duration? askedAt;
  bool open = false;
  int missed = 0;
  bool quiet = false;

  /// Whether a question was ever answered. Who never did gets one question
  /// per opening of the chat, and the next only after a "here" of theirs.
  bool answers = false;

  /// Whether a question went since the chat was opened.
  bool asked = false;

  /// The own signs of the last [SignService.onlineFor] which said "here", by
  /// id. A "here" which names one of them shows "online".
  final Map<String, Duration> recent = {};

  Duration? onlineUntil;

  /// The sender's time of their newest "gone".
  int? goneAt;
  Duration? answerAt;
  Duration? answeredAt;
  Duration? announceAt;
  Duration? readAt;
  Duration? firstRead;

  /// When "here" was last sent or received.
  Duration? hereAt;

  /// The read rows of signs on their way to the client.
  final List<int> flying = [];
}

/// The signs between this device and its contacts: when one is sent, what a
/// received one means. Nothing is ever sent without a reason: a chat on
/// screen, a question, the app coming up, something read.
class SignService {
  SignService(
    this._client,
    this._store,
    this._messages,
    this._outbox, {
    SignSettings? settings,
    DateTime Function()? now,
    Duration Function()? elapsed,
    Random? random,
    Timer Function(Duration, void Function())? createTimer,
  }) : _settings = settings ?? SignSettings(),
       _now = now ?? DateTime.now,
       _elapsed = elapsed ?? _stopwatch(),
       _random = random ?? Random(),
       _createTimer = createTimer ?? Timer.new {
    _messages.onHeard = _onHeard;
  }

  static Duration Function() _stopwatch() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  static const Duration askEvery = Duration(seconds: 45);
  static const Duration askAgain = Duration(seconds: 20);
  static const Duration onlineFor = Duration(seconds: 100);
  static const Duration answerGap = Duration(seconds: 10);
  static const Duration _gather = Duration(milliseconds: 200);
  static const Duration announceEvery = Duration(hours: 1);
  static const Duration announceSpread = Duration(seconds: 10);
  static const Duration askedPeriod = Duration(days: 7);
  static const Duration readAfter = Duration(seconds: 2);
  static const Duration readLatest = Duration(seconds: 5);
  static const Duration releaseEvery = Duration(minutes: 10);

  /// Between two signs of a chat over the resend bound.
  static const Duration overBoundEvery = Duration(minutes: 10);

  /// Read messages still to report which signs carry, the newest ones.
  static const int maxOpenRead = 10 * Sign.maxRead;

  /// Signs without anything from the contact, after which none is sent.
  static const int maxUnanswered = 20;

  final RedPandaClient _client;
  final SignRepository _store;
  final MessageRepository _messages;
  final OutboxService _outbox;
  final SignSettings _settings;
  final DateTime Function() _now;
  final Duration Function() _elapsed;
  final Random _random;
  final Timer Function(Duration, void Function()) _createTimer;

  bool _readReceipts = true;
  bool _showOnline = true;
  bool _visible = false;
  bool _connected = false;
  bool _announceWaits = false;
  bool _disposed = false;

  /// The switches as stored; null until read.
  final ValueNotifier<SignSwitches?> switches = ValueNotifier(null);

  final Map<String, _Contact> _contacts = {};
  final Map<String, StreamController<void>> _watchers = {};
  StreamSubscription<ConnectionStatus>? _connection;
  Timer? _timer;
  Future<void>? _loaded;
  Future<void> _pending = Future.value();

  bool get readReceipts => _readReceipts;
  bool get showOnline => _showOnline;

  /// Whether the timer runs.
  @visibleForTesting
  bool get hasTimer => _timer?.isActive ?? false;

  /// Completes once what was asked of the service so far is done.
  @visibleForTesting
  Future<void> get idle => _pending;

  Future<void> start() {
    _connection ??= _client.connectionStatus.listen((status) {
      final connected = status == ConnectionStatus.connected;
      if (connected == _connected) return;
      _connected = connected;
      if (connected) unawaited(_run(_onConnected));
    });
    return _load();
  }

  Future<void> _load() => _loaded ??= () async {
    try {
      final stored = await _settings.load();
      _readReceipts = stored.readReceipts;
      _showOnline = stored.showOnline;
    } catch (e) {
      // Nothing is told rather than what was switched off.
      _readReceipts = _showOnline = false;
      debugPrint('SignService: switches not read (${e.runtimeType})');
    }
    _publish();
  }();

  void _publish() {
    if (_disposed) return;
    switches.value = (readReceipts: _readReceipts, showOnline: _showOnline);
  }

  /// Completes once [switches] has a value.
  Future<void> loadSwitches() => _load();

  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    await _connection?.cancel();
    await _pending;
    _timer?.cancel();
    for (final watcher in _watchers.values) {
      unawaited(watcher.close());
    }
  }

  // One thing at a time; a send is never waited for in here.
  Future<void> _run(Future<void> Function() action) =>
      _pending = _pending.then((_) async {
        if (_disposed) return;
        try {
          await _load();
          await action();
        } catch (e) {
          debugPrint('SignService: sign (${e.runtimeType})');
        }
        _schedule();
      });

  _Contact _contact(String id) => _contacts[id] ??= _Contact();

  // --- What the screens report ---------------------------------------------

  Future<void> chatShown(String conversationId) => _run(() async {
    final c = _contact(conversationId)
      ..shown = true
      ..asked = false;
    _startAsking(c);
  });

  Future<void> chatHidden(String conversationId) => _run(() async {
    _contact(conversationId)
      ..shown = false
      ..askAt = null;
  });

  Future<void> appVisible(bool visible) => _run(() async {
    if (visible == _visible) return;
    _visible = visible;
    if (visible) {
      for (final c in _contacts.values) {
        c.asked = false;
        if (c.shown) _startAsking(c);
      }
      _announceWaits = true;
      await _onConnected();
      return;
    }
    _announceWaits = false;
    final now = _elapsed();
    // A copy: a contact may be removed while this waits.
    for (final MapEntry(key: id, value: c) in _contacts.entries.toList()) {
      // The monotonic clock may stand still while the device sleeps: nothing
      // of before counts for "online" afterwards.
      c
        ..askAt = null
        ..answerAt = null
        ..announceAt = null
        ..onlineUntil = null
        ..recent.clear();
      _changed(id);
      final here = c.hereAt;
      if (_showOnline &&
          _connected &&
          here != null &&
          now - here <= onlineFor) {
        await _send(id, presence: SignPresence.gone);
      }
    }
  });

  /// The incoming messages [messageIds] were on screen.
  Future<void> seen(String conversationId, Iterable<String> messageIds) =>
      _run(() async {
        if (!await _store.isContact(conversationId)) return;
        final ids = messageIds.toList();
        final marked = await _store.markSeen(
          conversationId,
          ids,
          _readReceipts ? ReadState.toReport : ReadState.never,
        );
        if (marked > 0 && _readReceipts) _readDue(_contact(conversationId));
      });

  /// Online and last online of the contact, now and on every change.
  Stream<ContactPresence> watch(String conversationId) => Stream.multi((out) {
    final changes = _watchers[conversationId] ??= StreamController.broadcast();
    ContactPresence? last;
    var reading = Future<void>.value();
    void read() => reading = reading.then((_) async {
      try {
        await _load();
        final presence = await presenceOf(conversationId);
        if (presence != last && !out.isClosed) out.add(last = presence);
      } catch (e) {
        debugPrint('SignService: sign (${e.runtimeType})');
      }
    });

    final sub = changes.stream.listen((_) => read(), onDone: out.close);
    out.onCancel = sub.cancel;
    read();
  });

  Future<ContactPresence> presenceOf(String conversationId) async {
    if (!_showOnline) return (online: false, lastOnline: null);
    final until = _contacts[conversationId]?.onlineUntil;
    final at = (await _store.row(conversationId))?.lastOnlineAt;
    return (
      online: until != null && until > _elapsed(),
      lastOnline: at == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              min(at, _now().millisecondsSinceEpoch),
            ),
    );
  }

  void _changed(String id) {
    final watcher = _watchers[id];
    if (watcher != null && !watcher.isClosed) watcher.add(null);
  }

  /// Throws if the switch could not be stored or applied.
  Future<void> setReadReceipts(bool on) => _change(() async {
    // Stored first: off must not be on again after a restart.
    await _settings.setReadReceipts(on);
    _readReceipts = on;
    _publish();
    if (!on) {
      await _store.neverReport();
      for (final c in _contacts.values) {
        c.readAt = c.firstRead = null;
      }
    }
  });

  /// Throws if the switch could not be stored.
  Future<void> setShowOnline(bool on) => _change(() async {
    await _settings.setShowOnline(on);
    _showOnline = on;
    _publish();
    for (final MapEntry(key: id, value: c) in _contacts.entries) {
      if (on && c.shown) {
        _startAsking(c);
      } else if (!on) {
        c
          ..askAt = null
          ..answerAt = null
          ..announceAt = null
          ..onlineUntil = null
          ..hereAt = null
          ..recent.clear();
      }
      _changed(id);
    }
  });

  /// As [_run], with a failure for the caller.
  Future<void> _change(Future<void> Function() action) async {
    Object? failure;
    await _run(() async {
      try {
        await action();
      } catch (e) {
        failure = e;
        rethrow;
      }
    });
    if (failure != null) throw failure!;
  }

  /// The contact is removed; its rows go with it.
  void forget(String conversationId) {
    _contacts.remove(conversationId);
    _changed(conversationId);
    _schedule();
  }

  // --- What is received ------------------------------------------------------

  /// Writes what [update] changes, once, and returns what follows from it, to
  /// be run after the commit. Nothing returned waits for the network.
  Future<Future<void> Function()?> store(SignReceived update) async {
    await _load();
    final id = update.conversationId;
    final sign = update.sign;
    var proof = false;
    var unconfirmed = const <String>[];
    var presence = SignPresence.unspecified;
    var release = false;
    var fresh = false;
    await _store.transaction(() async {
      if (!await _store.isContact(id)) return;
      final row = await _store.row(id);
      final memory = SignMemory.parse(row?.memory);
      if (memory.seen == update.id) return;
      fresh = true;
      memory.seen = update.id;
      final now = _now().millisecondsSinceEpoch;

      final lastSeen = sign.lastSeen;
      if (lastSeen != null) {
        final hex = HEX.encode(lastSeen);
        final at = memory.sent.indexWhere((s) => s.$1 == hex);
        if (at >= 0) {
          proof = true;
          // Only what the named sign carried is known to have arrived, and
          // the chain only up to it.
          final (_, rows, count) = memory.sent[at];
          await _store.markReported(rows);
          await _messages.confirmResends(id, '', count);
          memory.sent = [
            for (final (sign, carried, later) in memory.sent.skip(at + 1))
              (sign, carried, max(later - count, 0)),
          ];
        }
      }
      if (_readReceipts && sign.read.isNotEmpty) {
        unconfirmed = [
          for (final messageId in await _store.markReadByContact(id, [
            for (final read in sign.read) HEX.encode(read),
          ], at: _now()))
            if (await _messages.isUnconfirmed(id, messageId)) messageId,
        ];
        proof = proof || unconfirmed.isNotEmpty;
      }

      var lastOnline = row?.lastOnlineAt;
      var askedAt = row?.askedAt;
      if (_showOnline) {
        presence = sign.presence;
        if (presence == SignPresence.gone && update.sentAtMs < memory.here) {
          presence = SignPresence.unspecified;
        }
        if (presence == SignPresence.here) {
          memory.here = max(memory.here, update.sentAtMs);
        }
        final received = update.receivedAtMs;
        final plausible =
            received >= now - askedPeriod.inMilliseconds &&
            received <= now + const Duration(minutes: 5).inMilliseconds;
        if (plausible) {
          final at = min(received, now);
          if (sign.presence != SignPresence.unspecified) {
            lastOnline = lastOnline == null || lastOnline > now
                ? at
                : max(lastOnline, at);
          }
          if (sign.ask) askedAt = at;
        }
      }

      final resends = (await _messages.resendBound(id, [''])).isOver('');
      final releasedAt = row?.releasedAt;
      release =
          (releasedAt == null ||
              releasedAt > now ||
              now - releasedAt >= releaseEvery.inMilliseconds) &&
          (proof || !resends);
      await _store.write(
        id,
        ContactSignsCompanion(
          memory: Value(memory.toJson()),
          lastOnlineAt: Value(lastOnline),
          askedAt: Value(askedAt),
          releasedAt: release ? Value(now) : const Value.absent(),
          unanswered: const Value(0),
        ),
      );
    });
    if (!fresh) return null;
    return () async {
      // Each as the confirmation of it would be.
      for (final messageId in unconfirmed) {
        await _outbox.onChannelAck(
          ChannelAckUpdate(channelId: id, messageIdHex: messageId),
        );
      }
      if (release) {
        await _messages.noteHeard(id, '');
        _outbox.onSignOfLife(id);
      }
      unawaited(_run(() => _received(id, sign, presence, update.sentAtMs)));
    };
  }

  Future<void> _received(
    String id,
    Sign sign,
    SignPresence presence,
    int sentAtMs,
  ) async {
    final c = _contact(id);
    final now = _elapsed();
    if (presence == SignPresence.gone) {
      c
        ..onlineUntil = null
        ..goneAt = max(c.goneAt ?? sentAtMs, sentAtMs);
    } else if (presence == SignPresence.here) {
      c.hereAt = now;
      c.recent.removeWhere((_, at) => now - at > onlineFor);
      final named = sign.lastSeen;
      if (named != null && c.recent.containsKey(HEX.encode(named))) {
        // Sent before the newest "gone" and arrived after it. One older by
        // more than [onlineFor] comes from a clock which was set back.
        final gone = c.goneAt;
        if (gone == null ||
            sentAtMs > gone ||
            gone - sentAtMs > onlineFor.inMilliseconds) {
          c.onlineUntil = now + onlineFor;
        }
        c
          ..open = false
          ..missed = 0
          ..quiet = false
          ..answers = true;
        final last = c.askedAt;
        if (last != null && c.shown && _visible) {
          c.askAt = _later(last + askEvery, now);
        }
      }
    }
    if (sign.ask && _showOnline && _visible) {
      final earliest = c.answeredAt == null
          ? now
          : _later(c.answeredAt! + answerGap, now);
      c.answerAt ??= earliest + _gather;
    }
    if (!c.answers && presence == SignPresence.here && c.shown && _visible) {
      _startAsking(c);
    } else {
      _endQuiet(c);
    }
    // What was carried by signs which are dropped now is due again.
    if (_readReceipts) await _planRead(id);
    _changed(id);
  }

  void _onHeard(String id) => unawaited(
    _run(() async {
      await _store.heard(id);
      _endQuiet(_contact(id));
      // What no sign carried yet goes now.
      if (_readReceipts) await _planRead(id);
    }),
  );

  // --- When to send ----------------------------------------------------------

  static Duration _later(Duration a, Duration b) => a > b ? a : b;

  /// Asks as soon as the last question is [askAgain] old.
  void _startAsking(_Contact c) {
    c
      ..open = false
      ..missed = 0
      ..quiet = false
      ..askAt = null;
    if (!_visible || !_showOnline) return;
    final last = c.askedAt;
    c.askAt = last == null ? _elapsed() : _later(last + askAgain, _elapsed());
  }

  /// A sign of life ends the silence, and changes nothing else. Not for one who
  /// never answered and was asked already.
  void _endQuiet(_Contact c) {
    if (c.quiet && (c.answers || !c.asked) && c.shown && _visible) {
      _startAsking(c);
    }
  }

  void _readDue(_Contact c) {
    final now = _elapsed();
    final first = c.firstRead ??= now;
    final at = now + readAfter;
    c.readAt = at < first + readLatest ? at : first + readLatest;
  }

  Future<List<Message>> _read(String id) => _store.read(
    id,
    _now().subtract(askedPeriod),
    open: maxOpenRead,
    again: Sign.maxRead,
  );

  /// Whether another sign may go to the contact.
  Future<bool> _mayGo(String id, int unanswered, SignMemory memory) async {
    if (unanswered >= maxUnanswered) return false;
    final resends = await _messages.resendBound(id, ['']);
    // Signs end before the texts do.
    if (resends.isStopped('')) return false;
    if (!resends.isOver('')) return true;
    // Over the bound only after something of the contact, and rarely.
    final since = _now().millisecondsSinceEpoch - memory.sentAt;
    return unanswered == 0 &&
        (since < 0 || since >= overBoundEvery.inMilliseconds);
  }

  /// Sets the read report due if something was not carried by any sign yet
  /// and a sign may go.
  Future<void> _planRead(String id) async {
    final c = _contact(id);
    if (c.readAt != null || c.blocked) return;
    final row = await _store.row(id);
    final memory = SignMemory.parse(row?.memory);
    if (!await _mayGo(id, row?.unanswered ?? 0, memory)) return;
    final carried = {...memory.carried, ...c.flying};
    final open = (await _read(
      id,
    )).any((m) => m.readState == ReadState.toReport && !carried.contains(m.id));
    if (open) c.readAt = _elapsed() + readAfter;
  }

  Future<void> _onConnected() async {
    if (!_connected) return;
    final now = _now().millisecondsSinceEpoch;
    for (final c in _contacts.values) {
      if (c.shown && !c.quiet && c.askAt == null) _startAsking(c);
    }
    if (_readReceipts) {
      for (final id in await _store.toReport()) {
        await _planRead(id);
      }
    }
    if (!_announceWaits || !_visible) return;
    _announceWaits = false;
    if (!_showOnline) return;
    for (final row in await _store.rows()) {
      final asked = row.askedAt;
      final told = row.toldAt;
      if (asked == null ||
          asked > now ||
          now - asked > askedPeriod.inMilliseconds ||
          told != null &&
              told <= now &&
              now - told < announceEvery.inMilliseconds ||
          row.unanswered >= maxUnanswered) {
        continue;
      }
      _contact(row.conversationId).announceAt =
          _elapsed() +
          Duration(
            milliseconds: _random.nextInt(announceSpread.inMilliseconds),
          );
    }
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    if (_disposed) return;
    Duration? next;
    for (final c in _contacts.values) {
      for (final at in [
        c.askAt,
        c.answerAt,
        c.announceAt,
        c.readAt,
        c.onlineUntil,
      ]) {
        if (at != null && (next == null || at < next)) next = at;
      }
    }
    if (next == null) return;
    final wait = next - _elapsed();
    _timer = _createTimer(
      wait.isNegative ? Duration.zero : wait,
      () => unawaited(_run(_tick)),
    );
  }

  Future<void> _tick() async {
    final now = _elapsed();
    bool due(Duration? at) => at != null && at <= now;
    for (final id in _contacts.keys.toList()) {
      final c = _contacts[id];
      if (c == null) continue;
      if (due(c.onlineUntil)) {
        c.onlineUntil = null;
        _changed(id);
      }
      if (due(c.askAt)) await _ask(id, c);
      if (due(c.answerAt)) {
        c.answerAt = null;
        if (_visible && _showOnline && _connected) {
          c.answeredAt = now;
          await _send(id);
        }
      }
      if (due(c.announceAt)) {
        c.announceAt = null;
        if (_visible && _showOnline && _connected) {
          if (await _send(id)) {
            await _store.write(
              id,
              ContactSignsCompanion(
                toldAt: Value(_now().millisecondsSinceEpoch),
              ),
            );
          }
        }
      }
      if (due(c.readAt)) {
        c.readAt = c.firstRead = null;
        // More than one sign holds. Without a sign what comes from the
        // contact plans it again.
        if (_readReceipts && _connected && await _send(id)) {
          await _planRead(id);
        }
      }
    }
  }

  Future<void> _ask(String id, _Contact c) async {
    c.askAt = null;
    if (!_visible || !c.shown || !_showOnline) return;
    if (c.open) {
      c.open = false;
      if (++c.missed >= 2 || !c.answers) {
        c.quiet = true;
        return;
      }
    }
    // Without a connection none; the next one asks.
    if (!_connected) return;
    if (!await _send(id, ask: true, otherMailbox: c.missed == 1)) {
      c.quiet = !c.blocked;
    }
  }

  /// Counts one sign and hands it to the client; false when none may go.
  Future<bool> _send(
    String id, {
    bool ask = false,
    bool otherMailbox = false,
    SignPresence? presence,
  }) async {
    final c = _contact(id);
    if (c.blocked) return false;
    var rows = <int>[];
    Sign? sign;
    var count = 0;
    await _store.transaction(() async {
      if (!await _store.isContact(id) || !await _store.hasHeardFrom(id)) return;
      final row = await _store.row(id);
      final unanswered = row?.unanswered ?? 0;
      final memory = SignMemory.parse(row?.memory);
      // Whatever is heard, the chain must not run too far ahead of a proof.
      if (!await _mayGo(id, unanswered, memory)) return;
      final read = <Uint8List>[];
      if (_readReceipts) {
        final carried = {...memory.carried, ...c.flying};
        final all = await _read(id);
        bool open(Message m) => m.readState == ReadState.toReport;
        for (final m in [
          ...all.where((m) => open(m) && !carried.contains(m.id)),
          ...all.where((m) => open(m) && carried.contains(m.id)),
          ...all.where((m) => !open(m)),
        ]) {
          if (read.length == Sign.maxRead) break;
          final bytes = _bytes(m.messageId);
          if (bytes == null) continue;
          read.add(bytes);
          rows.add(m.id);
        }
      }
      final here = presence ?? SignPresence.here;
      sign = Sign(
        presence: _showOnline && (_visible || here == SignPresence.gone)
            ? here
            : SignPresence.unspecified,
        ask: ask,
        lastSeen: _bytes(memory.seen),
        read: read,
      );
      memory.sentAt = _now().millisecondsSinceEpoch;
      await _store.write(
        id,
        ContactSignsCompanion(
          unanswered: Value(unanswered + 1),
          memory: Value(memory.toJson()),
        ),
      );
      await _messages.noteResend(id, ['']);
      count = await _messages.resendCount(id, '');
    });
    final built = sign;
    if (built == null) return false;
    final at = _elapsed();
    if (ask) {
      c
        ..asked = true
        ..askedAt = at
        ..open = true
        ..askAt = at + askAgain;
    }
    // It answers as well as any.
    if (built.presence == SignPresence.here) {
      if (c.answerAt != null) c.answeredAt = at;
      c
        ..answerAt = null
        ..announceAt = null
        ..hereAt = at;
    }
    if (_readReceipts) c.readAt = c.firstRead = null;
    c.flying.addAll(rows);
    unawaited(_transmit(id, c, built, rows, count, otherMailbox, at));
    return true;
  }

  Future<void> _transmit(
    String id,
    _Contact c,
    Sign sign,
    List<int> rows,
    int count,
    bool otherMailbox,
    Duration at,
  ) async {
    try {
      final signId = await _client.sendSign(
        id,
        sign,
        otherMailbox: otherMailbox,
      );
      // Not only a question: what is fetched with it is named by the answer.
      if (sign.presence == SignPresence.here && _visible) {
        c.recent
          ..removeWhere((_, before) => at - before > onlineFor)
          ..[signId] = at;
      }
      await _run(
        () => _store.transaction(() async {
          rows.forEach(c.flying.remove);
          if (!await _store.isContact(id)) return;
          final memory = SignMemory.parse((await _store.row(id))?.memory);
          memory.sent.add((signId, rows, count));
          if (memory.sent.length > maxUnanswered) memory.sent.removeAt(0);
          await _store.write(
            id,
            ContactSignsCompanion(memory: Value(memory.toJson())),
          );
        }),
      );
    } on SignSendException catch (e) {
      rows.forEach(c.flying.remove);
      if (e.encrypted) return;
      await _run(() async {
        c.blocked = c.blocked || e.blocked;
        // The question did not go: no answer is missing.
        if (sign.ask) c.open = false;
        if (c.blocked) c.askAt = null;
        await _store.transaction(() async {
          final unanswered = (await _store.row(id))?.unanswered ?? 0;
          if (unanswered > 0) {
            await _store.write(
              id,
              ContactSignsCompanion(unanswered: Value(unanswered - 1)),
            );
          }
          await _messages.takeBackResend(id, ['']);
        });
      });
    } catch (e) {
      // It may have been encrypted: it stays counted.
      rows.forEach(c.flying.remove);
      debugPrint('SignService: sign (${e.runtimeType})');
    }
  }

  static Uint8List? _bytes(String? hex) {
    if (hex == null || hex.length != 2 * Sign.idLength) return null;
    try {
      return Uint8List.fromList(HEX.decode(hex));
    } on FormatException {
      return null;
    }
  }
}

final signServiceProvider = Provider<SignService>((ref) {
  final service = SignService(
    ref.watch(redPandaClientProvider),
    SignRepository(ref.watch(dbProvider)),
    ref.watch(messageRepositoryProvider),
    ref.watch(outboxServiceProvider),
  );
  ref.onDispose(() => unawaited(service.dispose()));
  return service;
});

/// The switches, null until read.
class SignSwitchesNotifier extends Notifier<SignSwitches?> {
  @override
  SignSwitches? build() {
    final service = ref.watch(signServiceProvider);
    void changed() => state = service.switches.value;
    service.switches.addListener(changed);
    ref.onDispose(() => service.switches.removeListener(changed));
    unawaited(service.loadSwitches());
    return service.switches.value;
  }
}

final signSwitchesProvider =
    NotifierProvider<SignSwitchesNotifier, SignSwitches?>(
      SignSwitchesNotifier.new,
    );

/// Online and last online of one contact.
final contactPresenceProvider = StreamProvider.autoDispose
    .family<ContactPresence, String>(
      (ref, id) => ref.watch(signServiceProvider).watch(id),
    );
