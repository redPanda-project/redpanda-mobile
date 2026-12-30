// Comparing words after pairing: the states of both sides over real ratchet
// sessions, with a transport that loses, repeats and reorders, restarts from
// what is stored, and a person in the middle who holds the QR secret.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/pairing.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';

import '../crypto_core/support/test_random_sources.dart';

const channel = 'chan';
final secret = List<int>.generate(32, (i) => i);

/// One phone: the live ratchet of the worker, and the two things the app
/// stores.
class Side {
  Side._(this.isCreator, this.ratchet, this.stored, this.pairing);

  final bool isCreator;
  RatchetSession ratchet;
  String stored;
  String pairing;

  /// The words which were shown here.
  List<String>? shown;

  /// What is on the way to the other side.
  final outbox = <Uint8List>[];

  static Future<Side> create({required bool isCreator}) async {
    final ratchet = await RatchetSession.create(
      channelKey: secret,
      isChannelCreator: isCreator,
    );
    final state = isCreator
        ? PairingState.creator(channel)
        : PairingState.joiner(channel);
    return Side._(isCreator, ratchet, ratchet.toStored(), state.toJson());
  }

  PairingState get state => PairingState.fromJson(pairing);

  void _set(PairingState next) {
    pairing = next.toJson();
    final words = next.result?.words;
    if (words != null) {
      if (shown != null) expect(words, shown, reason: 'shown words changed');
      shown = words;
    }
  }

  /// Sends [message]; with [save] false the app dies before the advanced
  /// ratchet is stored.
  Future<void> send(PairingMessage? message, {bool save = true}) async {
    if (message == null) return;
    outbox.add(
      await ratchet.encrypt(
        ChannelMessage(
          messageId: crypto.random.bytes(16),
          timestampMs: 1,
          content: '',
          pairingCommit: message.commit,
          pairingNonce: message.nonce,
        ),
        channel,
      ),
    );
    if (save) stored = ratchet.toStored();
  }

  Future<void> chat({bool save = true}) async {
    outbox.add(
      await ratchet.encrypt(
        ChannelMessage(
          messageId: crypto.random.bytes(16),
          timestampMs: 1,
          content: 'hi',
        ),
        channel,
      ),
    );
    if (save) stored = ratchet.toStored();
  }

  Future<void> repeat({bool save = true}) async {
    if (state.unfinished) await send(state.outgoing, save: save);
  }

  Future<void> receive(Uint8List payload, {bool save = true}) async {
    final ChannelMessage message;
    try {
      message = await ratchet.decrypt(payload, channel);
    } on RatchetException {
      return;
    } on AeadAuthenticationException {
      return;
    }
    final pairingMessage = message.isPairing
        ? await PairingMessage.received(message, ratchet, payload)
        : null;
    if (!save) return;
    stored = ratchet.toStored();
    final binding = RatchetSession.bindingOf(stored);
    final step = pairingMessage == null
        ? state.observe(binding)
        : state.receive(pairingMessage, binding);
    _set(step.state);
    if (step.reply) await send(step.state.outgoing);
  }

  /// The process dies; what is stored is all that is left.
  void restart() => ratchet = RatchetSession.fromJson(stored);
}

/// Delivers everything and repeats until nothing is left to do.
Future<void> settle(Side joiner, Side creator) async {
  for (var round = 0; round < 8; round++) {
    await joiner.repeat();
    await creator.repeat();
    while (joiner.outbox.isNotEmpty || creator.outbox.isNotEmpty) {
      if (joiner.outbox.isNotEmpty) {
        await creator.receive(joiner.outbox.removeAt(0));
      }
      if (creator.outbox.isNotEmpty) {
        await joiner.receive(creator.outbox.removeAt(0));
      }
    }
    if (!joiner.state.unfinished && creator.state.result != null) return;
  }
}

/// A random run of loss, repetition, reordering, chat messages and restarts.
/// With [losesSaves] a side can die after sending and before storing.
Future<void> disturb(
  Random random,
  Side joiner,
  Side creator, {
  bool losesSaves = false,
}) async {
  for (var i = 0; i < 30; i++) {
    final side = random.nextBool() ? joiner : creator;
    final other = identical(side, joiner) ? creator : joiner;
    final save = !losesSaves || random.nextInt(4) > 0;
    switch (random.nextInt(8)) {
      case 0 || 1:
        await side.repeat(save: save);
      case 2:
        await side.chat(save: save);
        if (!save) side.restart();
      case 3 || 4 || 5:
        if (other.outbox.isEmpty) break;
        final at = random.nextInt(other.outbox.length);
        final payload = random.nextInt(4) == 0
            ? other.outbox[at]
            : other.outbox.removeAt(at);
        await side.receive(payload, save: save);
        if (!save) side.restart();
      case 6:
        if (other.outbox.isNotEmpty) {
          other.outbox.removeAt(random.nextInt(other.outbox.length));
        }
      case 7:
        side.restart();
    }
    if (!save) side.restart();
  }
}

/// Many seeds with real key steps take a while on a slow machine.
const manySeeds = Timeout(Duration(minutes: 3));

void main() {
  test('both sides end with the same words', () async {
    final joiner = await Side.create(isCreator: false);
    final creator = await Side.create(isCreator: true);

    await settle(joiner, creator);

    expect(joiner.shown, hasLength(4));
    expect(creator.shown, joiner.shown);
    expect(creator.state.result!.light, joiner.state.result!.light);
    expect(joiner.state.result!.light, hasLength(16));
    expect(creator.state.outgoing, isNull);
  });

  test(
    'loss, repetition, reordering and restarts end in the same words',
    () async {
      for (var seed = 0; seed < 60; seed++) {
        final joiner = await Side.create(isCreator: false);
        final creator = await Side.create(isCreator: true);
        await disturb(Random(seed), joiner, creator);
        await settle(joiner, creator);

        expect(creator.shown, isNotNull, reason: 'seed $seed');
        expect(joiner.shown, creator.shown, reason: 'seed $seed');
        expect(joiner.state.failed || creator.state.failed, isFalse);
      }
    },
    timeout: manySeeds,
  );

  test('messages sent but not stored never lead to different words', () async {
    var both = 0;
    for (var seed = 0; seed < 60; seed++) {
      final joiner = await Side.create(isCreator: false);
      final creator = await Side.create(isCreator: true);
      await disturb(Random(seed), joiner, creator, losesSaves: true);
      await settle(joiner, creator);

      if (joiner.shown != null && creator.shown != null) {
        expect(joiner.shown, creator.shown, reason: 'seed $seed');
        both++;
      }
    }
    expect(both, greaterThan(24));
  }, timeout: manySeeds);

  test('the creator\'s first step sent but not stored: never words', () async {
    for (final lateCommit in [false, true]) {
      final joiner = await Side.create(isCreator: false);
      final creator = await Side.create(isCreator: true);
      await joiner.repeat();
      await joiner.repeat();
      final late = joiner.outbox.removeLast();
      await creator.ratchet.decrypt(joiner.outbox.removeAt(0), channel);
      await creator.chat(save: false);
      creator.restart();

      await joiner.receive(creator.outbox.removeAt(0));
      if (lateCommit) await creator.receive(late);
      await settle(joiner, creator);

      expect(joiner.shown, isNull);
      expect(creator.shown, isNull);
    }
  });

  test(
    'somebody in between, holding the QR secret, gives different words',
    () async {
      for (var seed = 0; seed < 40; seed++) {
        final joiner = await Side.create(isCreator: false);
        final creator = await Side.create(isCreator: true);
        // two ratchets of its own: one plays the creator, one the scanner
        final towardsJoiner = await Side.create(isCreator: true);
        final towardsCreator = await Side.create(isCreator: false);

        final halves = [
          () => settle(joiner, towardsJoiner),
          () => settle(towardsCreator, creator),
        ];
        if (seed.isOdd) halves.insert(0, halves.removeLast());
        for (final half in halves) {
          await half();
        }

        expect(joiner.shown, isNotNull);
        expect(creator.shown, isNotNull);
        expect(joiner.shown, isNot(creator.shown));
      }
    },
  );

  test('somebody in between who relays all unchanged: other words', () async {
    final joiner = await Side.create(isCreator: false);
    final creator = await Side.create(isCreator: true);
    final asCreator = (await Side.create(isCreator: true)).ratchet;
    final asJoiner = (await Side.create(isCreator: false)).ratchet;

    Future<void> relay(
      Side from,
      RatchetSession open,
      RatchetSession seal,
      Side to,
    ) async {
      final message = await open.decrypt(from.outbox.removeAt(0), channel);
      await to.receive(
        await seal.encrypt(
          ChannelMessage(
            messageId: message.messageId,
            timestampMs: 1,
            content: '',
            pairingCommit: message.pairingCommit,
            pairingNonce: message.pairingNonce,
          ),
          channel,
        ),
      );
    }

    await joiner.repeat();
    await relay(joiner, asCreator, asJoiner, creator);
    await relay(creator, asJoiner, asCreator, joiner);
    await relay(joiner, asCreator, asJoiner, creator);

    expect(joiner.shown, isNotNull);
    expect(creator.shown, isNotNull);
    expect(joiner.shown, isNot(creator.shown));
  });

  test('words and light of fixed values', () {
    String hex(int byte) => HEX.encode(List.filled(32, byte));
    final state = PairingState.fromJson(
      jsonEncode({
        'v': 1,
        'channel': channel,
        'creator': false,
        'failed': false,
        'own': hex(3),
        'commit': null,
        'peer': hex(2),
        'binding': hex(1),
      }),
    );

    expect(state.result!.words, ['rice', 'solid', 'sun', 'soft']);
    expect(HEX.encode(state.result!.light), '97f17744b92f62521621b233586329eb');
  });

  group('searching for equal words', () {
    // The person in between, reduced to the arithmetic, with words of 8 bits.
    // It has completed the side of the scanner, whose word is [target].
    int word(Uint8List binding, List<int> nC, List<int> nJ) =>
        PairingState.digestOf(binding, creatorNonce: nC, joinerNonce: nJ)[0];

    setUp(
      () => overrideCryptoForTesting(
        CryptoRoot.standard(random: SeededRandomSource(1)),
      ),
    );
    tearDown(resetCryptoForTesting);

    test('succeeds quickly where the number is chosen last', () {
      final binding = crypto.random.bytes(32);
      final nC = crypto.random.bytes(32);
      const target = 42;
      var tries = 1;
      while (word(binding, nC, crypto.random.bytes(32)) != target) {
        tries++;
        expect(tries, lessThan(5000));
      }
    });

    test('has one chance where the number was committed to first', () async {
      var equal = 0;
      for (var run = 0; run < 400; run++) {
        final binding = crypto.random.bytes(32);
        final mallory = PairingState.joiner(channel);
        final commit = mallory.outgoing!;
        final creator = PairingState.creator(
          channel,
        ).receive(commit, binding).state;
        final nC = creator.outgoing!.nonce!;
        const target = 42;

        // the number it committed to
        final honest = mallory
            .receive(creator.outgoing!, binding)
            .state
            .outgoing!;
        if (word(binding, nC, honest.nonce!) == target) equal++;

        // any better one is refused, for good
        var better = crypto.random.bytes(32);
        while (word(binding, nC, better) != target) {
          better = crypto.random.bytes(32);
        }
        final refused = creator
            .receive(PairingMessage.of(null, better)!, binding)
            .state;
        expect(refused.failed, isTrue);
        expect(refused.result, isNull);
        expect(refused.outgoing, isNull);
        expect(refused.receive(honest, binding).state.result, isNull);
      }
      // 400 runs at 1/256
      expect(equal, lessThan(8));
    });
  });

  group('one side', () {
    final binding = Uint8List(32)..[0] = 1;
    final otherBinding = Uint8List(32)..[0] = 2;

    /// Both states after the whole exchange.
    (PairingState, PairingState) finished() {
      var j = PairingState.joiner(channel);
      var c = PairingState.creator(channel);
      c = c.receive(j.outgoing!, binding).state;
      j = j.receive(c.outgoing!, binding).state;
      c = c.receive(j.outgoing!, binding).state;
      return (j, c);
    }

    test('a second commitment ends the comparison before the words', () {
      final creator = PairingState.creator(
        channel,
      ).receive(PairingState.joiner(channel).outgoing!, binding).state;

      final step = creator.receive(
        PairingState.joiner(channel).outgoing!,
        binding,
      );

      expect(step.state.failed, isTrue);
      expect(step.reply, isFalse);
      expect(step.state.outgoing, isNull);
    });

    test('late values change nothing once the words were shown', () {
      final (joiner, creator) = finished();
      final other = PairingMessage.of(null, crypto.random.bytes(32))!;
      final commit = PairingState.joiner(channel).outgoing!;

      for (final step in [
        joiner.receive(other, binding),
        creator.receive(other, binding),
        creator.receive(commit, binding),
      ]) {
        expect(step.state.result!.words, joiner.result!.words);
        expect(step.reply, isFalse);
      }
    });

    test('a different or lost binding takes the words away', () {
      final (joiner, creator) = finished();

      for (final state in [joiner, creator]) {
        for (final stored in [otherBinding, null]) {
          final next = state.observe(stored).state;
          expect(next.failed, isTrue);
          expect(next.result, isNull);
          expect(next.outgoing, isNull);
        }
      }
    });

    test('nothing is revealed before the binding is stored', () {
      final joiner = PairingState.joiner(channel);
      var creator = PairingState.creator(channel);

      final step = creator.receive(joiner.outgoing!, null);
      creator = step.state;
      expect(step.reply, isFalse);
      expect(creator.outgoing, isNull);
      // a number arriving now means nothing
      final early = creator.receive(
        PairingMessage.of(null, crypto.random.bytes(32))!,
        null,
      );
      expect(early.state.failed, isFalse);

      final bound = creator.observe(binding);
      expect(bound.reply, isTrue);

      final waiting = joiner.receive(bound.state.outgoing!, null);
      expect(waiting.reply, isFalse);
      expect(waiting.state.unfinished, isTrue);
      expect(waiting.state.result, isNull);
      expect(waiting.state.outgoing!.nonce, isNull);
      final done = waiting.state.observe(binding);
      expect(done.reply, isTrue);
      expect(done.state.outgoing!.nonce, isNotNull);
      expect(done.state.result, isNotNull);
    });

    test('a number without a commitment is dropped', () {
      final step = PairingState.creator(
        channel,
      ).receive(PairingMessage.of(null, crypto.random.bytes(32))!, binding);

      expect(step.state.failed, isFalse);
      expect(step.state.outgoing, isNull);
    });

    test('the state survives JSON', () {
      final (joiner, creator) = finished();

      for (final state in [joiner, creator, creator.fail()]) {
        final copy = PairingState.fromJson(state.toJson());
        expect(copy.toJson(), state.toJson());
        expect(copy.result?.words, state.result?.words);
      }
      expect(() => PairingState.fromJson('{}'), throwsFormatException);
    });

    test('only one field of 32 bytes is a message', () {
      final value = List<int>.filled(32, 1);
      expect(PairingMessage.of(value, null), isNotNull);
      expect(PairingMessage.of(null, value), isNotNull);
      expect(PairingMessage.of(value, value), isNull);
      expect(PairingMessage.of(null, null), isNull);
      expect(PairingMessage.of(value.sublist(1), null), isNull);
      expect(PairingMessage.of(null, const []), isNull);
    });
  });

  group('ratchet', () {
    Future<(RatchetSession, RatchetSession)> pair() async => (
      await RatchetSession.create(channelKey: secret, isChannelCreator: false),
      await RatchetSession.create(channelKey: secret, isChannelCreator: true),
    );

    ChannelMessage text(String content) => ChannelMessage(
      messageId: Uint8List(16),
      timestampMs: 1,
      content: content,
    );

    Future<void> roundTrips(RatchetSession j, RatchetSession c) async {
      for (var i = 0; i < 3; i++) {
        await c.decrypt(await j.encrypt(text('a'), channel), channel);
        await j.decrypt(await c.encrypt(text('b'), channel), channel);
      }
    }

    test('the binding is taken at the first step and never changes', () async {
      final (joiner, creator) = await pair();
      expect(RatchetSession.bindingOf(joiner.toStored()), isNull);
      expect(RatchetSession.bindingOf(creator.toStored()), isNull);

      await creator.decrypt(await joiner.encrypt(text('a'), channel), channel);
      final binding = RatchetSession.bindingOf(creator.toStored());
      expect(binding, hasLength(32));

      await joiner.decrypt(await creator.encrypt(text('b'), channel), channel);
      expect(RatchetSession.bindingOf(joiner.toStored()), binding);

      await roundTrips(
        RatchetSession.fromJson(joiner.toStored()),
        RatchetSession.fromJson(creator.toStored()),
      );
      await roundTrips(joiner, creator);
      expect(RatchetSession.bindingOf(joiner.toStored()), binding);
      expect(RatchetSession.bindingOf(creator.toStored()), binding);
    });

    test('a state from before has no binding', () async {
      final (joiner, creator) = await pair();
      // toJson is what was stored before
      final oldJoiner = RatchetSession.fromJson(joiner.toJson());
      final oldCreator = RatchetSession.fromJson(creator.toJson());

      await roundTrips(oldJoiner, oldCreator);

      expect(RatchetSession.bindingOf(oldJoiner.toStored()), isNull);
      expect(oldJoiner.toStored(), oldJoiner.toJson());
      // a creator whose first step was still ahead gets one
      expect(RatchetSession.bindingOf(oldCreator.toStored()), isNotNull);

      final again = RatchetSession.fromJson(oldCreator.toJson());
      expect(RatchetSession.bindingOf(again.toStored()), isNull);
      expect(again.toStored(), again.toJson());
    });

    test('a session which is not pairable never has a binding', () async {
      final joiner = await RatchetSession.create(
        channelKey: secret,
        isChannelCreator: false,
        pairable: false,
      );
      final creator = await RatchetSession.create(
        channelKey: secret,
        isChannelCreator: true,
      );
      await roundTrips(joiner, creator);

      expect(joiner.toStored(), joiner.toJson());
    });

    test('the keys of the opening chain can be forgotten', () async {
      final (joiner, creator) = await pair();
      // two messages of each opening chain arrive late
      final lateFromJoiner = await joiner.encrypt(text('1'), channel);
      await creator.decrypt(await joiner.encrypt(text('2'), channel), channel);
      final lateFromCreator = await RatchetSession.create(
        channelKey: secret,
        isChannelCreator: true,
      ).then((c) => c.encrypt(text('3'), channel));
      final first = await creator.encrypt(text('4'), channel);
      await joiner.decrypt(first, channel);
      expect(joiner.isOpening(lateFromCreator), isTrue);
      expect(joiner.isOpening(first), isFalse);
      expect(creator.isOpening(lateFromJoiner), isTrue);

      final restored = RatchetSession.fromJson(creator.toStored());
      expect((await restored.decrypt(lateFromJoiner, channel)).content, '1');
      await creator.forgetOpeningKeys();

      await expectLater(
        creator.decrypt(lateFromJoiner, channel),
        throwsA(anything),
      );
      await roundTrips(joiner, creator);
    });

    test('nothing of the binding shows in toJson', () async {
      final (joiner, creator) = await pair();
      await roundTrips(joiner, creator);
      final binding = HEX.encode(RatchetSession.bindingOf(joiner.toStored())!);

      expect(joiner.toJson(), isNot(contains(binding)));
      expect(joiner.toJson(), isNot(contains('pairing')));
    });
  });
}
