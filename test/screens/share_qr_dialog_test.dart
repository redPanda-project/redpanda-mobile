import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:redpanda/screens/chat/share_qr_dialog.dart';

void main() {
  testWidgets('the code is in the picture only, not as text', (tester) async {
    const secret = 'redpanda:secret-0123456789abcdef';
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      const MaterialApp(
        home: ShareChannelDialog(channelName: 'Mia', qrData: secret),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(QrImageView), findsOneWidget);
    // Text, SelectableText and the text fields all draw an EditableText or a
    // RichText.
    expect(find.textContaining(secret, findRichText: true), findsNothing);
    expect(find.byType(EditableText), findsNothing);
    expect(find.bySemanticsLabel(RegExp('secret-0123')), findsNothing);
    final node = tester.binding.rootPipelineOwner;
    final said = StringBuffer();
    void read(SemanticsNode n) {
      final data = n.getSemanticsData();
      said.writeln('${data.label} ${data.value} ${data.tooltip} ${data.hint}');
      n.visitChildren((child) {
        read(child);
        return true;
      });
    }

    node.visitChildren((owner) {
      final root = owner.semanticsOwner?.rootSemanticsNode;
      if (root != null) read(root);
    });
    expect(said.toString(), contains('Scan this QR code'));
    expect(said.toString(), isNot(contains('secret-0123')));
    semantics.dispose();
  });
}
