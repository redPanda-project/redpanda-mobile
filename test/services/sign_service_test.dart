// When a sign is sent and what a received one means: each rule, and the
// difficult courses one by one.

import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/sign_settings.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/sign_world.dart';

Duration s(int n) => Duration(seconds: n);

/// Takes nothing.
class _Full implements SharedPreferences {
  @override
  Future<bool> setBool(String key, bool value) async => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

int asks(Side side) => side.sent.where((sign) => sign.ask).length;

void main() {
  test('nothing is sent without a reason, and no timer runs', () async {
    final w = await World.create();

    await w.advance(const Duration(hours: 2));

    expect(w.mia.sent, isEmpty);
    expect(w.mia.service.hasTimer, isFalse);
  });

  test('an open chat asks, the answer shows online and is not answered, the '
      'next question follows after 45 s', () async {
    final w = await World.create();
    await w.ben.service.appVisible(true);

    await w.mia.show();
    await w.advance(s(5));

    expect(w.mia.sent.single.ask, isTrue);
    expect(w.mia.sent.single.presence, SignPresence.here);
    expect(w.ben.sent.single.ask, isFalse);
    expect(w.ben.sent.single.lastSeen, isNotNull);
    expect((await w.mia.presence).online, isTrue);
    expect((await w.mia.presence).lastOnline, isNotNull);

    await w.advance(s(39));
    expect(w.mia.sent, hasLength(1));
    await w.advance(s(5));
    expect(asks(w.mia), 2);
    expect(w.mia.otherMailbox, [false, false]);
  });

  test('an unanswered question is asked again after 20 s at another mailbox, '
      'then there is silence until a sign of life', () async {
    final w = await World.create();
    // Ben answered once; from then on what he sends is lost.
    await w.ben.service.appVisible(true);
    await w.mia.show();
    await w.advance(s(3));
    await w.mia.service.chatHidden(chat);
    w.loss[w.ben] = 1;
    await w.advance(s(60));
    w.mia.sent.clear();
    w.mia.otherMailbox.clear();

    await w.mia.service.chatShown(chat);
    await w.advance(s(19));
    expect(w.mia.sent, hasLength(1));
    await w.advance(s(2));
    expect(w.mia.otherMailbox, [false, true]);
    await w.advance(const Duration(minutes: 10));
    expect(w.mia.sent, hasLength(2));
    expect(w.mia.service.hasTimer, isFalse);

    w.loss.clear();
    await w.ben.write();
    await w.advance(s(2));
    expect(asks(w.mia), 3);
  });

  test('a contact who never answered gets one question per opening, and the '
      'next only after a "here" of theirs', () async {
    final w = await World.create();

    await w.mia.show();
    await w.advance(const Duration(minutes: 2));
    await w.ben.write();
    await w.advance(const Duration(minutes: 2));
    expect(asks(w.mia), 1);

    await w.mia.service.chatHidden(chat);
    await w.mia.service.chatShown(chat);
    await w.advance(const Duration(minutes: 2));
    expect(asks(w.mia), 2);
    expect(w.mia.service.hasTimer, isFalse);

    // Ben's app comes up: it tells of itself.
    await w.ben.show();
    await w.advance(const Duration(seconds: 30));
    expect(asks(w.mia), greaterThan(2));
    expect((await w.mia.presence).online, isTrue);
  });

  // Two texts a second apart share one read report. With every text reported
  // by itself the bound is reached at about the hundredth.
  test(
    '100 texts in pairs, one report a pair, of a contact who shows no '
    '"online": under the resend bound, the last read within a minute',
    () async {
      final w = await World.create();
      w.ben.settings.online = false;
      await w.ben.restart();
      await w.ben.service.appVisible(true);
      await w.mia.show();

      var last = '';
      for (var burst = 0; burst < 50; burst++) {
        for (var i = 0; i < 2; i++) {
          last = await w.ben.write();
          await w.advance(s(1));
          await w.mia.see();
        }
        await w.advance(s(43));
      }
      await w.advance(s(60));

      expect(await w.mia.resends, lessThan(100));
      expect((await w.ben.message(last)).readState, 1);
    },
  );

  test('a switch the platform could not store is a failure', () async {
    final settings = SignSettings(preferences: () async => _Full());

    await expectLater(settings.setReadReceipts(false), throwsStateError);
    await expectLater(settings.setShowOnline(false), throwsStateError);
  });

  test('a switch for "online" which cannot be stored keeps its state and '
      'says so', () async {
    final w = await World.create();
    w.mia.settings.broken = true;

    await expectLater(w.mia.service.setShowOnline(false), throwsStateError);

    expect(w.mia.service.showOnline, isTrue);
  });

  test('an unread message on opening: online within 10 s, though the question '
      'and the read report are fetched at once', () async {
    for (var offset = 0; offset < 5; offset++) {
      final w = await World.create();
      w
        ..poll = s(5)
        ..delay = const Duration(milliseconds: 100);
      await w.ben.service.appVisible(true);
      await w.ben.write();
      await w.advance(s(20 + offset));

      // The question goes at once, the bubbles are looked at just after.
      await w.mia.show();
      await w.advance(const Duration(milliseconds: 250));
      await w.mia.see();
      await w.advance(s(10));

      expect((await w.mia.presence).online, isTrue, reason: 'offset $offset');
    }
  });

  test('no question without a connection, one when it is back', () async {
    final w = await World.create();
    await w.mia.connect(false);

    await w.mia.show();
    await w.advance(s(60));
    expect(w.mia.sent, isEmpty);

    await w.mia.connect(true);
    await w.advance(s(1));
    expect(asks(w.mia), 1);
  });

  test('closing and opening again asks at most every 20 s', () async {
    final w = await World.create();
    await w.mia.show();
    await w.advance(s(1));

    for (var i = 0; i < 5; i++) {
      await w.mia.service.chatHidden(chat);
      await w.mia.service.chatShown(chat);
      await w.advance(s(1));
    }
    expect(w.mia.sent, hasLength(1));
    await w.advance(s(16));
    expect(w.mia.sent, hasLength(2));
  });

  test('questions are answered on screen only, at least 10 s apart', () async {
    final w = await World.create();
    Future<void> ask(int n) async {
      await w.ben.receive(
        SignMail(
          w.mia,
          w.base.add(w.time).millisecondsSinceEpoch,
          w.time,
          'f' * 31 + '$n',
          0,
          const Sign(presence: SignPresence.here, ask: true),
        ),
      );
      await w.advance(s(1));
    }

    await ask(1);
    expect(w.ben.sent, isEmpty);
    expect((await w.ben.row)!.askedAt, isNotNull);

    await w.ben.service.appVisible(true);
    await w.advance(s(11));
    final before = w.ben.sent.length;
    await ask(2);
    expect(w.ben.sent, hasLength(before + 1));
    await ask(3);
    expect(w.ben.sent, hasLength(before + 1));
    await w.advance(s(10));
    expect(w.ben.sent, hasLength(before + 2));
  });

  test('online ends 100 s after the last answer and at once on leaving, a '
      'leaving older than the last "here" is passed over', () async {
    final w = await World.create();
    await w.ben.service.appVisible(true);
    await w.mia.show();
    await w.advance(s(3));
    await w.mia.service.chatHidden(chat);
    await w.advance(s(95));
    expect((await w.mia.presence).online, isTrue);
    await w.advance(s(10));
    expect((await w.mia.presence).online, isFalse);

    await w.mia.service.chatShown(chat);
    await w.advance(s(3));
    expect((await w.mia.presence).online, isTrue);
    Future<void> gone(int sentAtMs, String id) async {
      await w.mia.receive(
        SignMail(
          w.ben,
          w.base.add(w.time).millisecondsSinceEpoch,
          w.time,
          id,
          sentAtMs,
          const Sign(presence: SignPresence.gone),
        ),
      );
      await w.settle();
    }

    await gone(1, 'a' * 32);
    expect((await w.mia.presence).online, isTrue);

    await w.ben.service.appVisible(false);
    await w.advance(s(3));
    expect(w.ben.sent.last.presence, SignPresence.gone);
    expect((await w.mia.presence).online, isFalse);
  });

  /// Mia asks and Ben answers; the answer is held back on its way, Ben leaves
  /// and Mia learns of that first.
  Future<(World, SignMail)> lateAnswer() async {
    final w = await World.create();
    await w.ben.service.appVisible(true);
    await w.mia.show();
    await w.advance(const Duration(milliseconds: 1500));
    final answer = w.mail.whereType<SignMail>().single;
    w.mail.remove(answer);
    await w.ben.service.appVisible(false);
    await w.advance(s(3));
    expect(w.ben.sent.last.presence, SignPresence.gone);
    return (w, answer);
  }

  test('a "here" which arrives after the "gone" sent later does not show '
      'online', () async {
    final (w, answer) = await lateAnswer();

    await w.mia.receive(answer);
    await w.settle();

    expect((await w.mia.presence).online, isFalse);
  });

  test('a contact whose clock was set back after leaving shows online '
      'again', () async {
    final (w, _) = await lateAnswer();
    w.ben.skew = const Duration(minutes: -10);
    await w.ben.service.appVisible(true);
    await w.mia.service.chatHidden(chat);
    await w.advance(s(30));
    await w.mia.service.chatShown(chat);
    await w.advance(s(5));

    expect((await w.mia.presence).online, isTrue);
  });

  test('an answer from before a restart does not show online', () async {
    final w = await World.create();
    await w.ben.service.appVisible(true);
    await w.mia.show();
    w.delay = s(30);
    await w.advance(s(10));
    await w.mia.restart();

    await w.advance(s(60));

    expect((await w.mia.presence).online, isFalse);
    expect((await w.mia.presence).lastOnline, isNotNull);
  });

  test(
    'last online takes only plausible mailbox times and never lies ahead',
    () async {
      final w = await World.create();
      var n = 0;
      Future<void> here(Duration offset) async {
        await w.mia.receive(
          SignMail(
            w.ben,
            w.base.add(w.time + offset).millisecondsSinceEpoch,
            w.time,
            '${++n}'.padLeft(32, 'a'),
            0,
            const Sign(presence: SignPresence.here),
          ),
        );
        await w.settle();
      }

      await here(const Duration(days: -8));
      await here(const Duration(minutes: 6));
      expect((await w.mia.presence).lastOnline, isNull);
      await here(const Duration(minutes: 4));
      expect((await w.mia.presence).lastOnline, w.mia.wall);

      // The clock is set back: what is stored lies ahead and is replaced.
      w.mia.skew = const Duration(days: -1);
      expect((await w.mia.presence).lastOnline, w.mia.wall);
      await here(const Duration(days: -1, hours: -1));
      expect(
        (await w.mia.presence).lastOnline,
        w.mia.wall.subtract(const Duration(hours: 1)),
      );
    },
  );

  test(
    'opening the app tells who asked in the last week, once an hour',
    () async {
      final w = await World.create();
      await w.mia.show();
      await w.advance(s(2));
      await w.mia.hide();
      await w.advance(s(5));
      expect(w.ben.sent, isEmpty);

      await w.ben.service.appVisible(true);
      await w.advance(s(10));
      expect(w.ben.sent.single.presence, SignPresence.here);
      expect(w.ben.sent.single.ask, isFalse);

      Future<void> reopen(Duration after) async {
        await w.ben.service.appVisible(false);
        await w.advance(after);
        w.ben.sent.clear();
        await w.ben.service.appVisible(true);
        await w.advance(s(11));
      }

      await reopen(const Duration(minutes: 30));
      expect(w.ben.sent, isEmpty);
      await reopen(const Duration(minutes: 31));
      expect(w.ben.sent, hasLength(1));
      await reopen(const Duration(days: 8));
      expect(w.ben.sent, isEmpty);
    },
  );

  test('seen messages go 2 s after the last, 5 s after the first at latest, '
      'and are read and delivered at the sender', () async {
    final w = await World.create();
    final ids = [for (var i = 0; i < 6; i++) await w.mia.write()];
    w.loss[w.ben] = 1; // the channel-ACKs
    await w.advance(s(2));
    w.loss.clear();

    for (final id in ids.take(5)) {
      await w.ben.service.seen(chat, [id]);
      await w.advance(const Duration(milliseconds: 1200));
    }
    expect(w.ben.sent.single.read, isNotEmpty);
    expect(w.ben.sent.single.presence, SignPresence.unspecified);
    await w.advance(s(3));
    final row = await w.mia.message(ids.first);
    expect(row.readState, 1);
    expect(row.status, MessageStatus.delivered);
  });

  test('more than one sign holds goes in further ones 2 s apart, nothing is '
      'lost', () async {
    final w = await World.create();
    final ids = [for (var i = 0; i < 150; i++) await w.mia.write()];
    await w.advance(s(10));

    await w.ben.see();
    await w.advance(s(20));

    for (final id in ids) {
      expect((await w.mia.message(id)).readState, 1, reason: id);
    }
  });

  test('read ids count as reported once the contact names a sign which carried '
      'them', () async {
    final w = await World.create();
    final id = await w.mia.write();
    await w.advance(s(2));
    await w.ben.see();
    await w.advance(s(5));
    expect((await w.ben.message(id)).readState, 1);

    await w.mia.show();
    await w.ben.service.appVisible(true);
    await w.advance(s(70));

    expect((await w.ben.message(id)).readState, 2);
  });

  test(
    'a proof counts for what the named sign carried, not for later ones',
    () async {
      final w = await World.create();
      final first = await w.mia.write();
      final second = await w.mia.write();
      await w.advance(s(2));
      w.delay = s(1);
      await w.ben.service.seen(chat, [first]);
      await w.advance(s(5));
      final named = w.mia.row.then((r) => r!.memory);
      expect(await named, isNotNull);
      w.loss[w.ben] = 1;
      await w.ben.service.seen(chat, [second]);
      await w.advance(s(5));
      w.loss.clear();

      await w.mia.show();
      await w.advance(s(3));

      expect((await w.ben.message(first)).readState, 2);
      expect((await w.ben.message(second)).readState, 1);
    },
  );

  test('a delivered message gets read without counting as a proof, unknown and '
      'incoming ids do nothing', () async {
    final w = await World.create();
    final id = await w.mia.write();
    await w.advance(s(3));
    final theirs = (await w.mia.incoming()).single;
    await w.mia.messages.noteResend(chat, ['']);

    await w.mia.receive(
      SignMail(
        w.ben,
        w.base.add(w.time).millisecondsSinceEpoch,
        w.time,
        'b' * 32,
        0,
        Sign(read: [_bytes(id), _bytes(theirs), _bytes('c' * 32)]),
      ),
    );
    await w.settle();

    expect((await w.mia.message(id)).readState, 1);
    expect((await w.mia.message(theirs)).readState, 0);
    expect(await w.mia.resends, 1);
    expect(w.mia.outbox.released, isNonZero);
  });

  test('receipts off: nothing read is told, also not later, and nothing '
      'received is taken', () async {
    final w = await World.create();
    final own = await w.ben.write();
    final id = await w.mia.write();
    await w.advance(s(3));
    await w.ben.service.setReadReceipts(false);

    await w.ben.see();
    await w.mia.see();
    await w.advance(s(10));

    expect(w.ben.sent, isEmpty);
    expect((await w.ben.message(own)).readState, 0);
    expect((await w.ben.message(id)).readState, 3);
    await w.ben.service.setReadReceipts(true);
    await w.ben.see();
    await w.advance(s(10));
    expect(w.ben.sent, isEmpty);
  });

  test('online off: no question, no answer, nothing kept or shown', () async {
    final w = await World.create();
    await w.ben.service.setShowOnline(false);
    await w.ben.show();
    await w.mia.show();
    await w.advance(const Duration(minutes: 2));

    expect(w.ben.sent, isEmpty);
    expect((await w.ben.row)!.askedAt, isNull);
    expect((await w.ben.row)!.lastOnlineAt, isNull);
    expect(await w.ben.presence, (online: false, lastOnline: null));
  });

  test('no sign before a message or a confirmation of the contact', () async {
    final w = await World.create(acquainted: false);

    await w.mia.show();
    await w.advance(s(60));
    expect(w.mia.sent, isEmpty);

    await w.ben.write();
    await w.advance(s(5));
    expect(asks(w.mia), 1);
  });

  test('a sign which encrypted nothing is not counted, a blocked chat is left '
      'alone', () async {
    final w = await World.create();
    w.mia.sendFailure = SignSendException(chat, 'no route');
    await w.mia.show();
    await w.advance(s(50));

    expect((await w.mia.row)!.unanswered, 0);
    expect(await w.mia.resends, 0);

    w.mia.sendFailure = SignSendException(chat, 'blocked', blocked: true);
    await w.advance(s(25));
    w.mia.sendFailure = null;
    await w.ben.write();
    await w.advance(const Duration(minutes: 2));
    expect(w.mia.sent, isEmpty);

    w.ben.sendFailure = SignSendException(chat, 'gone', encrypted: true);
    await w.ben.show();
    await w.advance(s(1));
    expect((await w.ben.row)!.unanswered, 1);
  });

  test('a sign lets waiting messages go at most every 10 minutes, over 100 '
      'resends only with a proof', () async {
    final w = await World.create();
    var n = 0;
    Future<void> sign() async {
      await w.mia.receive(
        SignMail(
          w.ben,
          w.base.add(w.time).millisecondsSinceEpoch,
          w.time,
          '${++n}'.padLeft(32, 'd'),
          0,
          const Sign(),
        ),
      );
      await w.settle();
    }

    await sign();
    await sign();
    expect(w.mia.outbox.released, 1);
    await w.advance(const Duration(minutes: 11));
    for (var i = 0; i < 100; i++) {
      await w.mia.messages.noteResend(chat, ['']);
    }
    await sign();
    expect(w.mia.outbox.released, 1);
  });

  test('while only one direction works signs end at 200 and the chain, '
      'channel-ACKs counted, stays short of the gap', () async {
    final w = await World.create();
    w.loss[w.mia] = 1;
    await w.mia.show();
    var most = 0;
    w.check = () async {
      if (w.mia.gap > most) most = w.mia.gap;
    };
    // Far enough apart that every text lets a sign go.
    for (var i = 0; i < 300; i++) {
      await w.ben.write();
      await w.advance(const Duration(minutes: 11));
      await w.mia.see();
    }

    expect(await w.mia.resends, 200);
    expect(most, greaterThan(450));
    expect(most, lessThan(512));
  });

  test('over the bound a sign goes only after something of the contact and '
      '10 min apart, and heals once the way is back', () async {
    final w = await World.create();
    // Ben answered once: he is asked again after each sign of life.
    await w.ben.service.appVisible(true);
    await w.mia.show();
    await w.advance(s(3));
    await w.mia.hide();
    await w.ben.service.appVisible(false);
    await w.advance(const Duration(minutes: 11));
    w.mia.sent.clear();
    for (var i = 0; i < 150; i++) {
      await w.mia.messages.noteResend(chat, ['']);
    }
    w.loss[w.mia] = 1;

    await w.mia.show();
    await w.advance(const Duration(hours: 1));
    expect(w.mia.sent, hasLength(1));
    await w.ben.write();
    await w.advance(s(5));
    expect(w.mia.sent, hasLength(2));
    await w.ben.write();
    await w.advance(const Duration(minutes: 8));
    expect(w.mia.sent, hasLength(2));

    w.loss.clear();
    await w.advance(const Duration(minutes: 3));
    await w.ben.write();
    await w.advance(s(5));
    await w.ben.show();
    await w.advance(s(5));

    expect(await w.mia.resends, lessThan(100));
  });

  test('a proof takes back the count up to the named sign only', () async {
    final w = await World.create();
    await w.mia.show();
    await w.advance(s(3));
    await w.mia.hide();
    await w.advance(s(3));
    w.loss[w.mia] = 1;
    for (var i = 0; i < 50; i++) {
      await w.mia.messages.noteResend(chat, ['']);
    }

    await w.ben.show();
    await w.advance(s(3));

    expect(await w.mia.resends, 50);
  });

  test('at the bound and in a blocked chat a seen message leaves no timer '
      'behind', () async {
    final w = await World.create();
    final first = await w.ben.write();
    final second = await w.ben.write();
    final third = await w.ben.write();
    await w.advance(s(5));
    await w.mia.db
        .into(w.mia.db.contactSigns)
        .insert(
          ContactSignsCompanion.insert(
            conversationId: chat,
            unanswered: const Value(20),
          ),
        );
    await w.mia.service.seen(chat, [first]);
    await w.advance(s(10));
    expect(w.mia.service.hasTimer, isFalse);

    await w.mia.db
        .update(w.mia.db.contactSigns)
        .write(const ContactSignsCompanion(unanswered: Value(0)));
    w.mia.sendFailure = SignSendException(chat, 'blocked', blocked: true);
    await w.mia.service.seen(chat, [second]);
    await w.advance(s(10));
    // Blocked by now.
    await w.mia.service.seen(chat, [third]);
    await w.advance(s(10));
    expect(w.mia.service.hasTimer, isFalse);
  });

  test('a message read long after it was written is reported', () async {
    final w = await World.create();
    final id = await w.mia.write();
    await w.advance(s(5));
    await w.advance(const Duration(days: 8));

    await w.ben.see();
    await w.advance(s(10));

    expect((await w.mia.message(id)).readState, 1);
  });

  test('of a long backlog only the newest 640 are reported, a contact who '
      'proves nothing gets no burst for each new one', () async {
    final w = await World.create();
    w.loss[w.mia] = 1;
    var n = 0;
    Future<String> incoming() async {
      final id = 'a${'${++n}'.padLeft(31, '0')}';
      await w.mia.messages.insertIncomingIfNew(
        messageId: id,
        conversationId: chat,
        body: const MessageBody(text: 'hi'),
        timestamp: w.mia.wall,
      );
      return id;
    }

    final ids = [for (var i = 0; i < 1500; i++) await incoming()];
    await w.mia.service.seen(chat, ids);
    await w.advance(const Duration(minutes: 3));

    expect(w.mia.sent, hasLength(10));
    final told = {for (final sign in w.mia.sent) ...sign.read.map(_hex)};
    expect(told, ids.skip(1500 - 640).toSet());
    for (var i = 0; i < 3; i++) {
      final before = w.mia.sent.length;
      await w.mia.messages.noteHeard(chat, '');
      await w.mia.service.seen(chat, [await incoming()]);
      await w.advance(const Duration(minutes: 3));
      expect(w.mia.sent.length - before, 1);
    }
  });

  test('after the app was hidden nothing from before shows online', () async {
    final w = await World.create();
    await w.ben.service.appVisible(true);
    await w.mia.show();
    await w.advance(s(3));
    expect((await w.mia.presence).online, isTrue);

    // The monotonic clock stands still, as on a device asleep.
    await w.mia.service.appVisible(false);
    await w.settle();
    await w.mia.connect(false);
    await w.mia.service.appVisible(true);
    await w.settle();
    expect((await w.mia.presence).online, isFalse);
  });

  test('an answer to a question from before the app was hidden does not show '
      'online', () async {
    final w = await World.create();
    await w.ben.service.appVisible(true);
    w.delay = s(5);
    await w.mia.show();
    await w.advance(s(1));
    // Without a connection no leaving is sent: the answer names the question.
    await w.mia.connect(false);
    await w.mia.service.appVisible(false);
    await w.mia.service.appVisible(true);

    await w.advance(s(20));

    expect(w.ben.sent, isNotEmpty);
    expect((await w.mia.presence).lastOnline, isNotNull);
    expect((await w.mia.presence).online, isFalse);
  });

  test('a contact removed while the app is hidden keeps no other from being '
      'told', () async {
    final w = await World.create();
    await w.mia.db
        .into(w.mia.db.channels)
        .insert(
          ChannelsCompanion.insert(
            conversationId: 'other',
            label: 'other',
            encryptionKey: '01' * 32,
            authPublicKey: '02' * 32,
          ),
        );
    await w.mia.messages.insertIncomingIfNew(
      messageId: '7' * 32,
      conversationId: 'other',
      body: const MessageBody(text: 'hi'),
      timestamp: w.mia.wall,
    );
    w.loss[w.mia] = 1;
    await w.mia.show();
    await w.mia.service.chatShown('other');
    await w.mia.service.chatHidden('third');
    await w.advance(s(1));

    w.mia.onClock = () {
      w.mia.onClock = null;
      w.mia.service.forget('third');
    };
    await w.mia.service.appVisible(false);
    await w.settle();

    expect(
      w.mia.sent.where((sign) => sign.presence == SignPresence.gone),
      hasLength(2),
    );
  });

  test('receipts are stored as off before anything is changed, and a failure '
      'is told', () async {
    final w = await World.create();
    await w.ben.write();
    await w.advance(s(5));
    await w.mia.connect(false);
    await w.mia.see();
    await w.mia.db.customStatement(
      'CREATE TRIGGER no_change BEFORE UPDATE ON messages '
      "BEGIN SELECT RAISE(ABORT, 'no'); END",
    );

    await expectLater(w.mia.service.setReadReceipts(false), throwsA(anything));

    expect(w.mia.settings.read, isFalse);
  });

  test('switches which cannot be read count as off', () async {
    final w = await World.create();
    w.mia.settings.broken = true;
    await w.mia.restart();

    expect(w.mia.service.readReceipts, isFalse);
    expect(w.mia.service.showOnline, isFalse);
  });

  test('a sign in a batch with a message is stored with it, one which cannot '
      'be written holds nothing back', () async {
    final w = await World.create();
    final sync = MessageSyncService(
      w.mia.client,
      w.mia.messages,
      OutboundHandleRepository(w.mia.db),
      w.mia.db,
      GroupRepository(w.mia.db),
      w.mia.outbox,
      signs: w.mia.service,
    )..start();
    addTearDown(sync.stop);
    Future<void> batch(String id, String sign) async {
      w.mia.client.stateController.add(
        ReceivedBatch(
          id: id,
          channelId: chat,
          updates: [
            SignReceived(
              conversationId: chat,
              id: sign * 32,
              receivedAtMs: w.mia.wall.millisecondsSinceEpoch,
              sentAtMs: 0,
              sign: const Sign(presence: SignPresence.here),
            ),
            DecryptedMessage(
              id: id * 32,
              body: const MessageBody(text: 'hi'),
              sentAtMs: 0,
              channelId: chat,
            ),
          ],
        ),
      );
      while (w.mia.client.confirmed.every((c) => c.$1 != id)) {
        await Future<void>(() {});
      }
      await w.settle();
    }

    await batch('1', 'a');
    expect((await w.mia.row)!.lastOnlineAt, isNotNull);
    expect(await w.mia.incoming(), contains('1' * 32));

    await w.mia.db.customStatement(
      'CREATE TRIGGER no_signs BEFORE UPDATE ON contact_signs '
      "BEGIN SELECT RAISE(ABORT, 'no'); END",
    );
    await batch('2', 'b');
    expect(await w.mia.incoming(), contains('2' * 32));
    expect(w.mia.client.confirmed.last.$2, isTrue);
  });

  group('difficult courses', () {
    test('the partner is away for weeks: 20 signs, then silence; back, they '
        'say so and all is counted anew', () async {
      final w = await World.create();
      w.loss[w.mia] = 1;
      for (var i = 0; i < 30; i++) {
        await w.mia.show();
        await w.advance(const Duration(hours: 24));
        await w.mia.hide();
      }
      expect(w.mia.sent, hasLength(20));
      expect((await w.mia.row)!.unanswered, 20);

      w.loss.clear();
      await w.ben.write();
      await w.advance(s(5));
      expect((await w.mia.row)!.unanswered, 0);
    });

    test('both at the bound: only the next message wakes them', () async {
      final w = await World.create();
      for (final side in [w.mia, w.ben]) {
        await side.db
            .into(side.db.contactSigns)
            .insert(
              ContactSignsCompanion.insert(
                conversationId: chat,
                unanswered: const Value(20),
              ),
            );
      }
      await w.mia.show();
      await w.ben.show();
      await w.advance(const Duration(hours: 1));
      expect([...w.mia.sent, ...w.ben.sent], isEmpty);

      await w.mia.write();
      await w.advance(s(10));
      expect(w.ben.sent, isNotEmpty);
      expect(w.mia.sent, isNotEmpty);
    });

    test('offline meanwhile: the telling in the mailbox gives last online, not '
        'online', () async {
      final w = await World.create();
      await w.mia.show();
      await w.advance(s(2));
      await w.mia.hide();
      await w.advance(s(5));
      w.delay = const Duration(hours: 3);
      await w.ben.service.appVisible(true);
      await w.advance(s(20));
      final told = w.mia.wall;
      await w.ben.service.appVisible(false);
      await w.advance(const Duration(hours: 4));

      final presence = await w.mia.presence;
      expect(presence.online, isFalse);
      expect(
        presence.lastOnline!.difference(told).abs(),
        lessThan(const Duration(minutes: 1)),
      );
    });

    test(
      'read before the ACK: delivered and read, the late ACK does nothing',
      () async {
        final w = await World.create();
        final id = await w.mia.write();
        w.loss[w.ben] = 1;
        await w.advance(s(2));
        w.loss.clear();
        await w.ben.see();
        await w.advance(s(5));
        final row = await w.mia.message(id);
        expect(row.status, MessageStatus.delivered);
        expect(row.readAt, isNotNull);
        expect(row.deliveredAt, isNotNull);

        await w.advance(s(60));
        await w.mia.receive(AckMail(w.ben, 0, w.time, id));
        expect((await w.mia.message(id)).status, MessageStatus.delivered);
        expect((await w.mia.message(id)).readState, 1);
        expect((await w.mia.message(id)).readAt, row.readAt);
        expect((await w.mia.message(id)).deliveredAt, row.deliveredAt);
      },
    );

    test('a lost read report travels with the next sign', () async {
      final w = await World.create();
      final id = await w.mia.write();
      await w.advance(s(2));
      w.loss[w.ben] = 1;
      await w.ben.see();
      await w.advance(s(5));
      w.loss.clear();
      expect((await w.mia.message(id)).readState, 0);

      await w.ben.show();
      await w.advance(s(5));
      expect(w.ben.sent.first.read, contains(equals(_bytes(id))));
      expect(w.ben.sent[1].ask, isTrue);
      expect(
        w.ben.sent[1].read,
        contains(equals(_bytes(id))),
        reason: '${[for (final x in w.ben.sent) (x.ask, x.read.length)]}',
      );
      expect((await w.mia.message(id)).readState, 1);
    });

    test('read offline: it waits and goes once connected', () async {
      final w = await World.create();
      final id = await w.mia.write();
      await w.advance(s(2));
      await w.ben.connect(false);
      await w.ben.see();
      await w.advance(const Duration(minutes: 5));
      expect(w.ben.sent, isEmpty);
      await w.ben.restart();
      expect((await w.ben.message(id)).readState, 1);

      await w.ben.connect(true);
      await w.advance(s(5));
      expect(w.ben.sent, hasLength(1));
      expect((await w.mia.message(id)).readState, 1);
    });

    test('two open phones: each asks and answers, nothing builds up', () async {
      final w = await World.create();
      await w.mia.show();
      await w.ben.show();
      await w.advance(const Duration(minutes: 10));

      expect(w.mia.sent.length + w.ben.sent.length, lessThanOrEqualTo(56));
      expect((await w.mia.presence).online, isTrue);
      expect((await w.ben.presence).online, isTrue);

      await w.mia.hide();
      await w.ben.service.chatHidden(chat);
      await w.advance(s(30));
      final count = w.mia.sent.length + w.ben.sent.length;
      await w.advance(const Duration(hours: 1));
      expect(w.mia.sent.length + w.ben.sent.length, count);
      expect(w.mia.service.hasTimer, isFalse);
      expect(w.ben.service.hasTimer, isFalse);
    });

    test(
      'a clock set ahead or back changes neither online nor the pace',
      () async {
        final w = await World.create();
        await w.ben.service.appVisible(true);
        await w.mia.show();
        await w.advance(s(3));
        w.mia.skew = const Duration(days: 2);
        expect((await w.mia.presence).online, isTrue);
        w.mia.skew = const Duration(days: -2);
        expect((await w.mia.presence).online, isTrue);
        await w.advance(s(46));
        expect(asks(w.mia), 2);
      },
    );

    test(
      'a removed contact: rows gone, nothing due, a late sign does nothing',
      () async {
        final w = await World.create();
        await w.mia.show();
        await w.advance(s(1));
        final sync = MessageSyncService(
          w.mia.client,
          w.mia.messages,
          OutboundHandleRepository(w.mia.db),
          w.mia.db,
          GroupRepository(w.mia.db),
          w.mia.outbox,
          signs: w.mia.service,
        );
        expect(await w.mia.row, isNotNull);

        await sync.removeContact(chat);
        await w.settle();
        await w.mia.receive(
          SignMail(w.ben, 0, w.time, 'e' * 32, 0, const Sign(ask: true)),
        );
        await w.advance(const Duration(minutes: 5));

        expect(await w.mia.row, isNull);
        expect(w.mia.sent, hasLength(1));
        expect(w.mia.service.hasTimer, isFalse);
      },
    );
  });
}

String _hex(Uint8List bytes) =>
    [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();

Uint8List _bytes(String hex) => Uint8List.fromList([
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);
