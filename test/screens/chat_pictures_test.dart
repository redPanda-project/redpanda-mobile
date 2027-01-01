import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/repositories/message_way_repository.dart';
import 'package:redpanda/repositories/picture_repository.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/screens/chat/chat_screen.dart';
import 'package:redpanda/screens/chat/picture_box.dart';
import 'package:redpanda/services/gallery_saver.dart';
import 'package:redpanda/services/picture_files.dart';
import 'package:redpanda/services/picture_picker.dart';
import 'package:redpanda/services/picture_preparation.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/chat_pictures.dart';
import '../helpers/fake_redpanda_client.dart';
import '../helpers/group_seed.dart';
import '../helpers/test_database.dart';

void main() {
  late AppDatabase db;
  late FakeRedPandaClient client;
  late PictureChat chat;
  final jpeg = drawnPicture(width: 64, height: 48);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = createTestDatabase();
    client = FakeRedPandaClient();
    chat = PictureChat(db, client);
    await chat.create();
  });

  tearDown(() async {
    await client.disconnect();
    await db.close();
  });

  Future<void> show(WidgetTester tester, {double scale = 1}) async {
    await tester.pumpWidget(
      chat.app(theme: buildAppTheme(Brightness.light), scale: scale),
    );
    await tester.pumpAndSettle();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
  }

  final button = find.byTooltip('Send a picture');
  final send = find.byTooltip('Send');

  Future<void> choose(WidgetTester tester, [String from = 'Gallery']) async {
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text(from));
    await tester.pumpAndSettle();
  }

  group('composer', () {
    testWidgets('one button opens camera or gallery, and picture and caption '
        'go as one', (tester) async {
      await show(tester);
      expect(
        tester
            .getSize(
              find.ancestor(of: button, matching: find.byType(IconButton)),
            )
            .shortestSide,
        greaterThanOrEqualTo(48),
      );
      chat.picker.picked = jpeg;

      await choose(tester, 'Camera');
      expect(chat.picker.sources, [ImageSource.camera]);
      expect(find.bySemanticsLabel('Photo to send'), findsOneWidget);
      await tester.enterText(find.byType(TextField), ' look ');
      await tester.tap(send);
      await tester.pumpAndSettle();

      expect(chat.sender.sends.single, (pictureChat, jpeg, 'look'));
      expect(await db.select(db.messages).get(), isEmpty);
      expect(find.bySemanticsLabel('Photo to send'), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      await unmount(tester);
    });

    testWidgets('the cross drops the picture and keeps the text', (
      tester,
    ) async {
      await show(tester);
      chat.picker.picked = jpeg;
      await tester.enterText(find.byType(TextField), 'draft');
      await choose(tester);

      await tester.tap(find.byTooltip('Remove photo'));
      await tester.pumpAndSettle();

      expect(find.bySemanticsLabel('Photo to send'), findsNothing);
      expect(find.text('draft'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('leaving the chat drops the picture', (tester) async {
      await show(tester);
      chat.picker.picked = jpeg;
      await choose(tester);

      await tester.pumpWidget(
        chat.app(open: false, theme: buildAppTheme(Brightness.light)),
      );
      await show(tester);

      expect(find.bySemanticsLabel('Photo to send'), findsNothing);
      await unmount(tester);
    });

    testWidgets('a caption over 900 bytes is said before sending', (
      tester,
    ) async {
      await show(tester);
      chat.picker.picked = jpeg;
      await choose(tester);

      await tester.enterText(find.byType(TextField), 'ä' * 451);
      await tester.pump();
      expect(find.textContaining('caption is too long'), findsOneWidget);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(chat.sender.sends, isEmpty);
      expect(find.bySemanticsLabel('Photo to send'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'ä' * 450);
      await tester.pump();
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(chat.sender.sends, hasLength(1));
      await unmount(tester);
    });

    testWidgets('while it is prepared sending waits', (tester) async {
      final ready = Completer<Uint8List>();
      chat.prepare = (_) => ready.future;
      await show(tester);
      chat.picker.picked = jpeg;
      await tester.enterText(find.byType(TextField), 'look');
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gallery'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(send);
      await tester.pump();
      expect(chat.sender.sends, isEmpty);
      expect(await db.select(db.messages).get(), isEmpty);

      ready.complete(jpeg);
      await tester.pumpAndSettle();
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(chat.sender.sends, hasLength(1));
      await unmount(tester);
    });

    for (final (name, set, sentence)
        in <(String, void Function(PictureChat), String)>[
          (
            'too large',
            (c) =>
                c.prepare = (_) async =>
                    throw const PictureUnreadableException(tooLarge: true),
            'This photo is too large.',
          ),
          (
            'not readable',
            (c) =>
                c.prepare = (_) async =>
                    throw const PictureUnreadableException(),
            'This photo cannot be read.',
          ),
          (
            'HEIC',
            (c) {
              c.picker.picked = Uint8List.fromList([
                0,
                0,
                0,
                24,
                ...ascii.encode('ftypheic'),
                0,
              ]);
              c.prepare = (_) async => throw const PictureUnreadableException();
            },
            'This phone cannot read HEIC photos. Choose a JPEG.',
          ),
          (
            'refused',
            (c) => c.picker.failure = PicturePickFailure.accessDenied,
            "Allow access to your photos in the phone's settings.",
          ),
        ]) {
      testWidgets('an error is one sentence: $name', (tester) async {
        await show(tester);
        chat.picker.picked = jpeg;
        set(chat);

        await choose(tester);

        expect(find.text(sentence), findsOneWidget);
        await tester.tap(find.byTooltip('Dismiss'));
        await tester.pumpAndSettle();
        expect(find.text(sentence), findsNothing);
        await unmount(tester);
      });
    }

    testWidgets('a picture which does not go comes back with its caption', (
      tester,
    ) async {
      chat.sender.failure = StateError('full');
      await show(tester);
      chat.picker.picked = jpeg;
      await choose(tester);
      await tester.enterText(find.byType(TextField), 'look');

      await tester.tap(send);
      await tester.pumpAndSettle();

      expect(find.text('Could not send the photo. Try again.'), findsOneWidget);
      expect(find.text('look'), findsOneWidget);
      expect(find.bySemanticsLabel('Photo to send'), findsOneWidget);
      await unmount(tester);
    });

    for (final fails in [false, true]) {
      testWidgets('what is answered goes with the picture'
          '${fails ? ' and comes back with it' : ''}', (tester) async {
        if (fails) chat.sender.failure = StateError('full');
        await chat.text('question', messageId: 'a' * 32);
        await show(tester);
        chat.picker.picked = jpeg;
        await tester.longPress(find.text('question'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Reply'));
        await tester.pumpAndSettle();
        await choose(tester);
        // Both are there.
        expect(find.text('Reply to Mia'), findsOneWidget);
        expect(find.bySemanticsLabel('Photo to send'), findsOneWidget);

        await tester.tap(send);
        await tester.pumpAndSettle();

        expect(chat.sender.replies, fails ? isEmpty : ['a' * 32]);
        expect(
          find.text('Reply to Mia'),
          fails ? findsOneWidget : findsNothing,
        );
        await unmount(tester);
      });
    }

    testWidgets('a cancelled second pick leaves the first one to be prepared', (
      tester,
    ) async {
      final ready = Completer<Uint8List>();
      chat.prepare = (_) => ready.future;
      await show(tester);
      chat.picker.picked = jpeg;
      // Not settling: the progress never stops by itself.
      Future<void> frames() async {
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
      }

      Future<void> pick() async {
        await tester.tap(button);
        await frames();
        await tester.tap(find.text('Gallery'));
        await frames();
      }

      await pick();
      chat.picker.picked = null;
      await pick();
      expect(chat.picker.sources, hasLength(2));
      ready.complete(jpeg);
      await tester.pumpAndSettle();

      expect(find.bySemanticsLabel('Photo to send'), findsOneWidget);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(chat.sender.sends, hasLength(1));
      await unmount(tester);
    });

    /// Sends a picture with a caption which fails once [meanwhile] is done.
    Future<void> failAfter(
      WidgetTester tester,
      Future<void> Function() meanwhile,
    ) async {
      final gate = chat.sender.gate = Completer<void>();
      await show(tester);
      chat.picker.picked = jpeg;
      await choose(tester);
      await tester.enterText(find.byType(TextField), 'the caption');
      await tester.tap(send);
      await tester.pumpAndSettle();
      await meanwhile();
      chat.sender.failure = StateError('full');
      gate.complete();
      await tester.pumpAndSettle();
    }

    String typed(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField)).controller!.text;

    testWidgets('a caption which did not go stands before what was typed '
        'meanwhile', (tester) async {
      await failAfter(
        tester,
        () => tester.enterText(find.byType(TextField), 'n'),
      );

      expect(typed(tester), 'the caption n');
      await unmount(tester);
    });

    testWidgets('a picture which comes back with too long a caption says '
        'that first', (tester) async {
      await failAfter(
        tester,
        () => tester.enterText(find.byType(TextField), 'ä' * 450),
      );

      expect(find.textContaining('caption is too long'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a picture which did not go does not replace a newer one', (
      tester,
    ) async {
      final newer = drawnPicture(width: 48, height: 48);
      await failAfter(tester, () {
        chat.picker.picked = newer;
        return choose(tester);
      });

      expect(find.text('Could not send the earlier photo.'), findsOneWidget);
      chat.sender.failure = null;
      chat.sender.gate = null;
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(chat.sender.sends.single.$2, newer);
      await unmount(tester);
    });

    testWidgets('the chat is remembered while the picker is open', (
      tester,
    ) async {
      await show(tester);
      String? during;
      chat.picker.whileOpen = () async => during =
          (await SharedPreferences.getInstance()).getString('picture_chat');

      await choose(tester);

      expect(during, pictureChat);
      expect(
        (await SharedPreferences.getInstance()).getString('picture_chat'),
        isNull,
      );
      await unmount(tester);
    });

    testWidgets('a picture lost with the app is there again on opening its '
        'chat, and only there', (tester) async {
      chat.picker.lost = jpeg;
      SharedPreferences.setMockInitialValues({'picture_chat': 'another'});
      await show(tester);
      expect(chat.picker.lostAsked, 0);
      await unmount(tester);

      SharedPreferences.setMockInitialValues({'picture_chat': pictureChat});
      await show(tester);
      expect(find.bySemanticsLabel('Photo to send'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('nothing in groups', (tester) async {
      await seedGroup(db);
      await tester.pumpWidget(chat.app(chat: 'g'));
      await settle(tester);
      expect(send, findsOneWidget);
      expect(button, findsNothing);
      await unmount(tester);
    });

    testWidgets('a photo with a place in it has none in the bytes handed on', (
      tester,
    ) async {
      final photo = img.Image(width: 64, height: 48);
      photo.exif.gpsIfd['GPSLatitudeRef'] = 'N';
      photo.exif.imageIfd['Model'] = 'place-marker';
      final original = img.encodeJpg(photo);
      expect(latin1.decode(original), contains('place-marker'));
      chat.picker.picked = original;
      // The real preparing, which needs real time.
      final done = Completer<void>();
      chat.prepare = (bytes) async {
        final ready = await preparePicture(bytes);
        done.complete();
        return ready;
      };
      await show(tester);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Gallery'));
        for (var i = 0; !done.isCompleted; i++) {
          expect(i, lessThan(500));
          await tester.pump(const Duration(milliseconds: 100));
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      await tester.tap(send);
      await tester.pumpAndSettle();

      final sent = chat.sender.sends.single.$2;
      expect(latin1.decode(sent), isNot(contains('place-marker')));
      expect(latin1.decode(sent), isNot(contains('Exif')));
      await unmount(tester);
    });
  });

  group('bubble', () {
    testWidgets('each state has its sentence, never an empty bubble', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await chat.picture(state: PictureState.open);
      await chat.picture(state: PictureState.refused);
      await chat.picture(state: PictureState.expired);
      await chat.picture(
        state: PictureState.needsNewerApp,
        id: 'msg:message-4',
      );
      await chat.picture(state: PictureState.unusable, id: 'msg:message-5');
      await chat.picture(row: false);
      await chat.picture();

      await show(tester);

      expect(find.text('Photo is on its way'), findsOneWidget);
      expect(find.text('Photo did not arrive.'), findsNWidgets(3));
      expect(find.text('This photo needs a newer app.'), findsOneWidget);
      expect(find.text('Photo not found.'), findsNWidgets(2));
      await unmount(tester);
    });

    testWidgets('its size does not change when the file arrives, and the '
        'caption stands below', (tester) async {
      final id = await chat.picture(state: PictureState.open, caption: 'hills');
      await show(tester);
      final before = tester.getRect(find.byType(PictureBox));

      chat.files[await nameOf(db, id)] = jpeg;
      await chat.setState(id, PictureState.complete);
      await tester.pumpAndSettle();

      expect(tester.getRect(find.byType(PictureBox)), before);
      final image = tester.widget<Image>(
        find.descendant(
          of: find.byType(PictureBox),
          matching: find.byType(Image),
        ),
      );
      expect(image.image, isA<ResizeImage>());
      expect(
        tester.getTopLeft(find.text('hills')).dy,
        greaterThanOrEqualTo(before.bottom),
      );
      await unmount(tester);
    });

    testWidgets('read aloud with sender, caption and time', (tester) async {
      await chat.picture(
        caption: 'hills',
        at: DateTime(2030, 1, 1, 13, 52),
        bytes: jpeg,
      );
      await show(tester);

      expect(
        find.bySemanticsLabel(RegExp(r'Photo from Mia, hills\s+1:52.PM')),
        findsOneWidget,
      );
      await unmount(tester);
    });

    for (final (name, state, status, says) in [
      (
        'on its way',
        SendState.sending,
        MessageStatus.delivered,
        'In the mailbox',
      ),
      ('complete', SendState.complete, MessageStatus.delivered, 'Delivered'),
      (
        'refused',
        SendState.failed,
        MessageStatus.delivered,
        'Photo not delivered',
      ),
      ('given up', SendState.failed, MessageStatus.failed, 'Not sent'),
    ]) {
      testWidgets('own picture $name reads "$says"', (tester) async {
        await chat.picture(
          mine: true,
          state: state,
          status: status,
          bytes: jpeg,
        );
        await show(tester);
        expect(find.text(says), findsOneWidget);
        final row = (await db.select(db.messages).get()).single;
        expect(row.status, status);
        await unmount(tester);
      });
    }

    testWidgets('the details of a message without its picture do not say it '
        'was not sent', (tester) async {
      await chat.picture(
        mine: true,
        state: SendState.failed,
        status: MessageStatus.delivered,
        caption: 'Meet at 3?',
        bytes: jpeg,
      );
      await show(tester);

      await tester.longPress(find.text('Meet at 3?'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Info'));
      await tester.pumpAndSettle();

      // Under the bubble and in the sheet.
      expect(find.text('Photo not delivered'), findsNWidgets(2));
      expect(find.textContaining('Could not be delivered'), findsNothing);
      expect(find.text('Send again now'), findsNothing);
      await unmount(tester);
    });

    testWidgets('the line under an open picture of a way follows the photo', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await chat.picture(
        mine: true,
        state: SendState.sending,
        status: MessageStatus.pending,
        caption: 'look',
        bytes: jpeg,
      );
      await MessageWayRepository(db).storeAttempt(
        MessageWaysUpdate(
          channelId: pictureChat,
          messageIdHex: 'message-1',
          attemptId: 'aa',
          handedOverAtMs: DateTime.now().millisecondsSinceEpoch,
          ways: [
            MessageWay(
              index: 0,
              entryId: '01' * 20,
              stationIds: const [],
              mailboxId: '02' * 20,
              hostId: null,
              endsAtHost: false,
              asksReceipt: false,
              viaReplyPath: false,
            ),
          ],
        ),
      );
      await show(tester);
      await tester.longPress(find.text('look'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Info'));
      await tester.pumpAndSettle();
      // Under the bubble and in the sheet.
      expect(find.text('Sending…'), findsNWidgets(2));

      await (db.update(
        db.messages,
      )).write(const MessagesCompanion(status: Value(MessageStatus.delivered)));
      await tester.pumpAndSettle();

      expect(find.text('Photo not complete.'), findsOneWidget);
      expect(find.text('Sending…'), findsNothing);
      await unmount(tester);
    });

    testWidgets('a waiting picture behind an older one says so after "Send '
        'again", as the outbox decides', (tester) async {
      tester.view.physicalSize = const Size(800, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (var i = 0; i < picturePlaces - 1; i++) {
        await chat.picture(mine: true, state: SendState.sending, bytes: jpeg);
      }
      for (final caption in ['older', 'newer']) {
        await chat.picture(
          mine: true,
          state: SendState.waiting,
          status: MessageStatus.pending,
          caption: caption,
          bytes: jpeg,
        );
      }
      await show(tester);

      await tester.longPress(find.text('newer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Info'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send again now'));
      await tester.pumpAndSettle();

      expect(
        find.widgetWithText(SnackBar, 'Waiting for earlier photos'),
        findsOneWidget,
      );
      await unmount(tester);
    });

    testWidgets('"Read" only once the contact has all of it, and the line '
        'of the text before stays', (tester) async {
      final at = DateTime.now().subtract(const Duration(minutes: 1));
      await chat.text(
        'before',
        mine: true,
        at: at,
        readState: 1,
        messageId: 'text',
      );
      final id = await chat.picture(
        mine: true,
        state: SendState.sending,
        bytes: jpeg,
        readState: 1,
      );
      await show(tester);
      expect(find.textContaining('Read'), findsOneWidget);
      expect(find.text('In the mailbox'), findsOneWidget);
      expect(
        tester.getTopLeft(find.textContaining('Read')).dy,
        lessThan(tester.getTopLeft(find.byType(PictureBox)).dy),
      );

      await chat.setState(id, SendState.complete);
      await tester.pumpAndSettle();
      expect(find.text('In the mailbox'), findsNothing);
      expect(
        tester.getTopLeft(find.textContaining('Read')).dy,
        greaterThan(tester.getTopLeft(find.byType(PictureBox)).dy),
      );
      await unmount(tester);
    });

    testWidgets('eight pictures on their way: the ninth waits, also after '
        '"Send again", and a text does not', (tester) async {
      tester.view.physicalSize = const Size(800, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (var i = 0; i < picturePlaces; i++) {
        await chat.picture(mine: true, state: SendState.sending, bytes: jpeg);
      }
      await chat.picture(
        mine: true,
        state: SendState.waiting,
        status: MessageStatus.pending,
        bytes: jpeg,
      );
      await chat.text('later', mine: true);

      await show(tester);
      const waits = 'Waiting for earlier photos';
      expect(find.text(waits), findsOneWidget);
      expect(find.text('Delivered'), findsOneWidget);

      await tester.longPress(find.text(waits));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Info'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send again now'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(SnackBar, waits), findsOneWidget);
      expect(find.textContaining('Sending again'), findsNothing);
      await unmount(tester);
    });

    testWidgets('large font leaves no overflow', (tester) async {
      tester.view.physicalSize = const Size(360, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await chat.picture(state: PictureState.needsNewerApp);
      await chat.picture(caption: 'A caption which takes a line or two');
      await chat.picture(mine: true, state: SendState.failed, bytes: jpeg);
      chat.picker.picked = jpeg;
      await show(tester, scale: 2);
      await choose(tester);
      await tester.enterText(find.byType(TextField), 'ä' * 451);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      await unmount(tester);
    });

    testWidgets('the reading place stays when a picture completes above and '
        'below it', (tester) async {
      final start = DateTime(2030, 1, 1, 8);
      DateTime at(int i) => start.add(Duration(minutes: i));
      for (var i = 0; i < 10; i++) {
        await chat.text('old $i', at: at(i));
      }
      final above = await chat.picture(state: PictureState.open, at: at(10));
      for (var i = 11; i < 16; i++) {
        await chat.text('mid $i', at: at(i));
      }
      final below = await chat.picture(state: PictureState.open, at: at(16));
      for (var i = 17; i < 22; i++) {
        await chat.text('new $i', at: at(i));
      }
      await show(tester);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 420));
      await tester.pumpAndSettle();
      final read = find.text('mid 13');
      final place = tester.getTopLeft(read);

      for (final id in [above, below]) {
        chat.files[await nameOf(db, id)] = jpeg;
        await chat.setState(id, PictureState.complete);
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(read), place);
      }
      await unmount(tester);
    });
  });

  group('details of a picture the contact does not have in full', () {
    for (final (state, headline, mailbox) in [
      (SendState.sending, null, true),
      (SendState.failed, 'Photo not delivered', false),
    ]) {
      testWidgets('list neither "Delivered" nor "Read", state $state', (
        tester,
      ) async {
        // The message itself arrived and was read.
        await chat.picture(
          mine: true,
          state: state,
          bytes: jpeg,
          status: MessageStatus.delivered,
          readState: 1,
        );
        await show(tester);
        await tester.longPress(find.byType(PictureBox));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Info'));
        await tester.pumpAndSettle();

        final sheet = find.byType(BottomSheet);
        Finder inSheet(String text) =>
            find.descendant(of: sheet, matching: find.text(text));
        expect(inSheet('Written'), findsOneWidget);
        expect(inSheet('In the mailbox'), mailbox ? findsOne : findsNothing);
        if (headline != null) expect(inSheet(headline), findsOneWidget);
        expect(inSheet('Delivered'), findsNothing);
        expect(inSheet('Read'), findsNothing);
        await unmount(tester);
      });
    }
  });

  group('full view', () {
    testWidgets('a tap on a picture whose file is gone gives the details', (
      tester,
    ) async {
      await chat.picture();
      await show(tester);

      await tester.tap(find.byType(PictureBox));
      await tester.pumpAndSettle();

      expect(find.text('Sent'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsNothing);
      await unmount(tester);
    });

    testWidgets('what arrives behind it stays unread until it is closed', (
      tester,
    ) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await chat.picture(bytes: jpeg);
      final router = GoRouter(
        initialLocation: '/chat/$pictureChat',
        routes: [
          GoRoute(
            path: '/chat/:id',
            builder: (_, state) =>
                ChatScreen(conversationId: state.pathParameters['id']!),
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...chat.overrides,
            routerProvider.overrideWithValue(router),
          ],
          child: MaterialApp.router(
            theme: buildAppTheme(Brightness.light),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<int> readUpTo() async =>
          (await db.select(db.chatStates).getSingle()).readUpTo;
      final before = await readUpTo();
      await tester.tap(find.byType(PictureBox));
      await tester.pumpAndSettle();

      final behind = await chat.text('behind', messageId: 'behind');
      await tester.pumpAndSettle();
      expect(await readUpTo(), before);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(await readUpTo(), behind);
      await unmount(tester);
    });

    testWidgets('a drag from the left edge leaves the full picture', (
      tester,
    ) async {
      await chat.picture(bytes: jpeg);
      await show(tester);
      await tester.tap(find.byType(PictureBox));
      await tester.pumpAndSettle();

      await tester.timedDragFrom(
        const Offset(5, 300),
        const Offset(600, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();

      expect(find.byType(InteractiveViewer), findsNothing);
      expect(find.byType(PictureBox), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a tap shows it in full, "Save" alone saves, and says how it '
        'went', (tester) async {
      await chat.picture(bytes: jpeg);
      await show(tester);
      await tester.tap(find.byType(PictureBox));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(chat.saver.saved, isEmpty);

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(chat.saver.saved, [jpeg]);
      expect(find.text('Saved to your gallery.'), findsOneWidget);

      chat.saver.failure = GallerySaveFailure.noSpace;
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Not saved. There is no space left.'), findsOneWidget);

      await tester.tap(find.text('Info'));
      await tester.pumpAndSettle();
      expect(find.text('Sent'), findsOneWidget);
      await unmount(tester);
    });
  });
}

Future<String> nameOf(AppDatabase db, String id) async {
  final row = (await db.select(db.pictures).get()).singleWhere(
    (r) => r.id == id,
  );
  return PictureFiles.name(row.conversationId, row.id, outgoing: row.outgoing);
}
