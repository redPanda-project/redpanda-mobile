import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/screens/channels/channel_status_screen.dart';
import 'package:redpanda/services/channel_health.dart';
import 'package:redpanda/shared/providers.dart';

import '../helpers/test_database.dart';

void main() {
  testWidgets('a stored contact of the other protocol is being looked for, '
      'without one the QR code is asked for', (tester) async {
    final db = createTestDatabase();
    addTearDown(db.close);
    for (final (id, text) in [
      ('aa' * 20, "Looking for the recipient's new mailbox."),
      (null, "Scan the recipient's QR code to enable sending."),
    ]) {
      final row = ChannelRow(
        openCode: false,
        nameByHand: false,
        conversationId: 'chan',
        label: 'contact',
        encryptionKey: '',
        authPublicKey: '',
        counterpartOhId: id,
      );
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            healthTickProvider.overrideWith((ref) => Stream.value(0)),
            channelRowProvider.overrideWith((ref, _) => Stream.value(row)),
            ownHandleProvider.overrideWith((ref, _) => Stream.value(null)),
            conversationStatsProvider.overrideWith(
              (ref, _) => const Stream.empty(),
            ),
            connectionStatusProvider.overrideWith(
              (ref) => const Stream.empty(),
            ),
            peerCountProvider.overrideWith((ref) => const Stream.empty()),
            channelHealthProvider.overrideWith(
              (ref, _) => const ChannelHealth(ChannelHealthLevel.unknown, []),
            ),
            // a bare id without key counts on 23 only
            outboundHandleRepositoryProvider.overrideWithValue(
              OutboundHandleRepository(db, protocol24: true),
            ),
          ],
          child: const MaterialApp(
            home: ChannelStatusScreen(conversationId: 'chan'),
          ),
        ),
      );
      await tester.pump();
      await tester.scrollUntilVisible(find.text(text), 200);
      expect(find.text(text), findsOneWidget);
    }
  });
}
