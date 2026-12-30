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
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/main.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/services/channel_health.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/shared/providers.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

const _size = Size(390, 780);
const _pixelRatio = 2.0;
const _outDir = 'docs/images';

// A contact's id is the hash of its public key; this one belongs to 01 01 01 …
const _mia = '72cd6e8422c407fb6d098690f1130b7ded7ec2f7f5e1d30bd9d521f015363793';
const _group = 'weekend-hike';
const _me = 'member-me';
const _ben = 'member-ben';
const _miaMember = 'member-mia';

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
      .insert(UsersCompanion.insert(uuid: 'me', username: 'Alex'));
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
  await channel('ben', 'Ben', '02');
  await channel('grandma', 'Grandma', '03');
  await channel('neighbours', 'Next door', '04');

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
  for (final (id, name) in [
    (_me, 'Alex'),
    (_miaMember, 'Mia'),
    (_ben, 'Ben'),
  ]) {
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
}

void main() {
  setUpAll(_loadFonts);

  Future<void> shoot(
    WidgetTester tester, {
    required String name,
    required String location,
    Brightness brightness = Brightness.light,
    String? channelSecret,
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
    await _seed(db, channelSecret ?? '00' * 32);

    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: ProviderScope(
          overrides: [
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
        await tester.pump(const Duration(milliseconds: 100));
      }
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
      location: '/chat/$_mia',
      // Not a valid secret on purpose: the QR code in the picture must not
      // open a channel.
      channelSecret: 'demo-code-from-the-readme',
      before: () async {
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('QR code'));
      },
    );
  });
}
