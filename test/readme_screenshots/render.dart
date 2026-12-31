// Renders the screenshots of the README from the real app with made-up chats:
//
//   flutter test test/readme_screenshots/render.dart
//
// writes docs/images/screen-*.png. No device, no network, no real data. Named
// without _test, so that a plain `flutter test` does not write files.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/main.dart';
import 'package:redpanda/repositories/chat_light_repository.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/screens/pairing/words_screen.dart';
import 'package:redpanda/services/pairing_service.dart';
import 'package:redpanda/services/channel_health.dart';
import 'package:redpanda/services/contact_code_service.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

const _size = Size(390, 780);
const _pixelRatio = 2.0;
const _outDir = 'docs/images';

// A contact's id is the hash of its public key; these belong to 01 01 01 …,
// 02 02 02 … and 03 03 03 …
const _mia = '72cd6e8422c407fb6d098690f1130b7ded7ec2f7f5e1d30bd9d521f015363793';
const _benChat =
    '75877bb41d393b5fb8455ce60ecd8dda001d06316496b14dfa7f895656eeca4a';
const _noraChat =
    '648aa5c579fb30f38af744d97d6ec840c7a91277a499a0d780f3e7314eca090b';
const _group = 'weekend-hike';
const _me = 'member-me';
const _ben = 'member-ben';
const _miaMember = 'member-mia';

/// A code whose secret is not a valid one on purpose: the QR code in the
/// picture must not open a chat.
class _DemoCode implements ContactCodeService {
  static final _channel = Channel(
    label: unnamedContact,
    channelSecret: 'demo-code-from-the-readme'.codeUnits,
    encryptionKey: List.filled(32, 1),
    // Of no contact, or the code would count as used.
    authPublicKey: List.filled(32, 9),
  );

  @override
  Future<Channel> openCode() async => _channel;

  @override
  Future<Channel> newCode() async => _channel;

  @override
  Future<bool> ensureMailbox(String conversationId) async => true;
}

class _DemoClient extends FakeRedPandaClient {
  @override
  Stream<int> get peerCountStream => Stream.value(4);
}

Future<void> _loadFonts() async {
  final fonts =
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
      '/material_fonts';
  Future<ByteData> read(String name) async =>
      ByteData.sublistView(await File('$fonts/$name').readAsBytes());
  final roboto = FontLoader('Roboto');
  for (final style in ['Regular', 'Medium', 'Bold']) {
    roboto.addFont(read('Roboto-$style.ttf'));
  }
  await roboto.load();
  await (FontLoader(
    'MaterialIcons',
  )..addFont(read('MaterialIcons-Regular.otf'))).load();
}

Future<void> _seed(AppDatabase db, String channelSecret) async {
  await db
      .into(db.users)
      .insert(UsersCompanion.insert(uuid: 'me', username: 'Tom'));
  // Each contact needs a key of its own: the overview knows its rows by id.
  Future<void> channel(String id, String label, String keyByte) => db
      .into(db.channels)
      .insert(
        ChannelsCompanion.insert(
          conversationId: id,
          label: label,
          encryptionKey: '00' * 32,
          authPublicKey: keyByte * 32,
          channelSecret: Value(channelSecret),
        ),
      );
  await channel(_mia, 'Mia', '01');
  await channel(_benChat, 'Ben', '02');
  await channel(_noraChat, 'Nora', '03');

  await db
      .into(db.groupChannels)
      .insert(
        GroupChannelsCompanion.insert(
          groupId: _group,
          label: 'Weekend hike',
          myMemberId: _me,
          mySignSeed: '00' * 32,
          myX25519Priv: '00' * 32,
          keyEpoch: const Value(1),
        ),
      );
  for (final (id, name) in [(_me, 'Tom'), (_miaMember, 'Mia'), (_ben, 'Ben')]) {
    await db
        .into(db.groupMembers)
        .insert(
          GroupMembersCompanion.insert(
            groupId: _group,
            memberId: id,
            displayName: name,
            x25519Pub: '00' * 32,
            role: id == _me ? 0 : 1,
          ),
        );
  }

  var minute = 0;
  Future<void> message(
    String conversation,
    String content, {
    String? from,
    bool mine = false,
    int status = MessageStatus.delivered,
  }) => db
      .into(db.messages)
      .insert(
        MessagesCompanion.insert(
          conversationId: conversation,
          content: content,
          timestamp: DateTime(2026, 6, 1, 18, minute++),
          status: mine ? status : MessageStatus.received,
          type: 0,
          senderMemberId: Value(from),
          direction: Value(
            mine ? MessageDirection.outgoing : MessageDirection.incoming,
          ),
        ),
      );

  await message(_benChat, 'See you at practice', mine: true);
  await message(_noraChat, 'Thanks for the recipe!');

  await message(_mia, 'Hey! Is this the new messenger you told me about?');
  await message(_mia, 'Yes! No phone number, no account.', mine: true);
  await message(_mia, 'So who runs the server?');
  await message(
    _mia,
    'Nobody. And everybody. Anyone can run a node.',
    mine: true,
  );
  await message(_mia, 'Even me?');
  await message(_mia, 'Even your Raspberry Pi.', mine: true);
  await message(_mia, 'Ok, now I am curious');
  await message(
    _mia,
    'Come over, I will show you',
    mine: true,
    status: MessageStatus.routed,
  );

  await message(_group, 'Saturday looks sunny. Who is in?', from: _miaMember);
  await message(_group, 'Me! I bring coffee.', mine: true);
  await message(_group, 'In. Can someone pick me up?', from: _ben);
  await message(_group, 'Sure, 8:30 at your place', mine: true);
  await message(_group, '8:30 is still night, but fine', from: _ben);
  await message(
    _group,
    'I found a trail with a lake halfway. Bring a towel!',
    from: _miaMember,
  );
  await message(
    _group,
    'Perfect, see you on Saturday',
    mine: true,
    status: MessageStatus.routed,
  );

  // All read but Nora's.
  for (final chat in [_mia, _group]) {
    await db
        .into(db.chatStates)
        .insert(
          ChatStatesCompanion.insert(
            conversationId: chat,
            readUpTo: const Value(1000),
          ),
        );
  }
}

void main() {
  setUpAll(_loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> shoot(
    WidgetTester tester, {
    required String name,
    required String location,
    Brightness brightness = Brightness.light,
    List<Override> overrides = const [],
    Future<void> Function()? before,
  }) async {
    WidgetsApp.debugAllowBannerOverride = false;
    debugDisableShadows = false;
    tester.view
      ..physicalSize = _size * _pixelRatio
      ..devicePixelRatio = _pixelRatio
      ..padding = const FakeViewPadding(top: 36 * _pixelRatio);
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);

    final db = createTestDatabase();
    final client = _DemoClient();
    await _seed(db, '00' * 32);
    // The code of the invite picture and its mailbox: in no chat list.
    await db
        .into(db.channels)
        .insert(
          ChannelsCompanion.insert(
            conversationId: _DemoCode._channel.id,
            label: unnamedContact,
            encryptionKey: '00' * 32,
            authPublicKey: '09' * 32,
            openCode: const Value(true),
          ),
        );
    await db
        .into(db.outboundHandles)
        .insert(
          OutboundHandlesCompanion.insert(
            ohId: '07' * 20,
            keypairBytes: Uint8List(32),
            serverEndpoint: 'node:1',
            expiresAt: DateTime.now().add(const Duration(days: 7)),
            conversationId: Value(_DemoCode._channel.id),
          ),
        );

    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: ProviderScope(
          overrides: [
            ...overrides,
            // Mia's light and words, without a real comparison.
            chatLightsProvider.overrideWith((ref) => Stream.value({_mia: 0})),
            pairingViewProvider.overrideWith(
              (ref, id) => Stream.value(
                id == _mia
                    ? PairingWords(
                        const ['river', 'lamp', 'winter', 'stone'],
                        Uint8List.fromList([0, 40, 90, 200, 10]),
                        compared: true,
                      )
                    : const PairingNone(),
              ),
            ),
            dbProvider.overrideWithValue(db),
            redPandaClientProvider.overrideWithValue(client),
            channelHealthProvider.overrideWith(
              (ref, id) => const ChannelHealth(ChannelHealthLevel.healthy, []),
            ),
          ],
          child: const MyApp(),
        ),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MyApp)),
    );
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        // Database answers and picture files arrive outside the fake time.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      for (final element in find.byType(Image).evaluate().toList()) {
        await tester.runAsync(
          () => precacheImage((element.widget as Image).image, element),
        );
      }
      await tester.pump();
    }

    await settle();
    container.read(routerProvider).go(location);
    await settle();
    if (before != null) {
      await before();
      await settle();
    }

    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: _pixelRatio);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(_outDir).create(recursive: true);
      await File(
        '$_outDir/screen-$name.png',
      ).writeAsBytes(png!.buffer.asUint8List());
      image.dispose();
    });

    await tester.runAsync(container.read(groupServiceProvider).stop);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
    await client.disconnect();
    await db.close();
    debugDisableShadows = true;
    WidgetsApp.debugAllowBannerOverride = true;
  }

  testWidgets('chat list', (tester) async {
    await shoot(tester, name: 'chats', location: '/');
  });

  testWidgets('chat', (tester) async {
    await shoot(tester, name: 'chat', location: '/chat/$_mia');
  });

  testWidgets('group chat, dark', (tester) async {
    await shoot(
      tester,
      name: 'group',
      location: '/chat/$_group',
      brightness: Brightness.dark,
    );
  });

  testWidgets('invite by QR code', (tester) async {
    await shoot(
      tester,
      name: 'invite',
      location: '/channels/create',
      overrides: [
        contactCodeServiceProvider.overrideWith((ref) => _DemoCode()),
      ],
    );
  });
}
