// `RatchetSession.sendsBeyondCode`, also for a state restored after a restart
// and for one of a chat from before words were compared.

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/ratchet.dart';

import 'v3_receive_test.dart' show channelId, channelKey, chat;

/// As after a restart, without what only newer versions stored.
RatchetSession restarted(RatchetSession session) =>
    RatchetSession.fromJson(session.toJson());

Future<bool> beyond(RatchetSession session) =>
    session.sendsBeyondCode(channelKey);

void main() {
  test('only an answer of the contact leaves the code behind', () async {
    var scanner = await RatchetSession.create(
      channelKey: channelKey,
      isChannelCreator: false,
    );
    var shower = await RatchetSession.create(
      channelKey: channelKey,
      isChannelCreator: true,
    );
    expect(await beyond(scanner), isFalse);
    expect(await beyond(shower), isFalse);

    // what the shower sends before it has heard anything
    final early = await shower.encrypt(chat(1, 'a'), channelId);
    await scanner.decrypt(early, channelId);
    scanner = restarted(scanner);
    expect(await beyond(scanner), isFalse);

    final first = await scanner.encrypt(chat(2, 'b'), channelId);
    await shower.decrypt(first, channelId);
    shower = restarted(shower);
    expect(await beyond(shower), isTrue);

    final reply = await shower.encrypt(chat(3, 'c'), channelId);
    await scanner.decrypt(reply, channelId);
    scanner = restarted(scanner);
    expect(await beyond(scanner), isTrue);
  });
}
