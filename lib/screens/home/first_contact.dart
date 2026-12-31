import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/screens/home/home_header.dart';
import 'package:redpanda/screens/home/home_notices.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/widgets/crash_report_card.dart';
import 'package:redpanda/shared/widgets/panda_page.dart';

/// The overview before there is any chat.
class FirstContact extends StatelessWidget {
  const FirstContact({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.welcomeOf(context);
    return PandaPage(
      notices: const [
        FirstContactHeader(),
        SafeArea(
          top: false,
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              UpdateNotice(),
              PlatformNotice(),
              Padding(
                padding: EdgeInsets.only(top: 8),
                child: CrashReportCard(),
              ),
            ],
          ),
        ),
      ],
      children: [
        const SheetTitle('Add your first contact'),
        const SizedBox(height: 12),
        Text(
          'One of you shows a code, the other scans it. '
          'No phone number, no account.',
          style: TextStyle(fontSize: 16, color: colors.soft),
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: () => context.push('/channels/join'),
          icon: const Icon(Icons.qr_code_scanner),
          label: const Text('Scan a code'),
        ),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: () => context.push('/channels/create'),
          icon: const Icon(Icons.qr_code),
          label: const Text('Show my code'),
        ),
      ],
    );
  }
}
