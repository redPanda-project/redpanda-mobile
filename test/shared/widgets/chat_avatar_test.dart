import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/widgets/chat_avatar.dart';

void main() {
  Future<void> show(WidgetTester tester, String label, {bool group = false}) =>
      tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: ChatAvatar(
              conversationId: 'chan-mia',
              label: label,
              isGroup: group,
            ),
          ),
        ),
      );

  test('a conversation id has one colour for good', () {
    // Fixed values: a change would recolour every chat on an update.
    expect(contactColor('chan-mia'), AppColors.contacts[0]);
    expect(contactColor('chan-tom'), AppColors.contacts[2]);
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
