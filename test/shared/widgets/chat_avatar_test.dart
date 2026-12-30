import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/repositories/chat_light_repository.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/widgets/chat_avatar.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    String label, {
    bool group = false,
    Map<String, int> lights = const {},
  }) => tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        chatLightsProvider.overrideWith((ref) => Stream.value(lights)),
      ],
      child: MaterialApp(
        home: Center(
          child: ChatAvatar(
            conversationId: 'chan-mia',
            label: label,
            isGroup: group,
          ),
        ),
      ),
    ),
  );

  Gradient gradient(WidgetTester tester) =>
      (tester.widget<Container>(find.byType(Container)).decoration!
              as BoxDecoration)
          .gradient!;

  test('a conversation id has one gradient for good', () {
    // Fixed values: a change would recolour every chat on an update.
    expect(contactColors('chan-mia'), AppColors.contacts[4]);
    expect(contactColors('chan-tom'), AppColors.contacts[5]);
  });

  testWidgets('the gradient is that of the light, without one that of the id', (
    tester,
  ) async {
    await show(tester, 'Mia');
    await tester.pump();
    final (top, bottom) = contactColors('chan-mia');
    expect(gradient(tester).colors, [top, bottom]);

    await show(tester, 'Mia', lights: {'chan-mia': 3});
    await tester.pump();
    final (first, second) = AppColors.contacts[3];
    expect(gradient(tester).colors, [first, second]);
  });

  testWidgets('shows the first letter, whole emoji included', (tester) async {
    await show(tester, ' mia');
    expect(find.text('M'), findsOneWidget);
    await show(tester, '👨‍👩‍👧 family');
    expect(find.text('👨‍👩‍👧'), findsOneWidget);
  });

  testWidgets('an empty name and a group get an icon', (tester) async {
    await show(tester, '  ');
    expect(find.byIcon(Icons.person_outline), findsOneWidget);
    await show(tester, 'Hike', group: true);
    expect(find.byIcon(Icons.group_outlined), findsOneWidget);
    expect(find.text('H'), findsNothing);
  });
}
