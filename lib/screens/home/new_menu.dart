import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/shared/app_theme.dart';

/// The plus at the bottom right, which offers what can be started.
class NewChatButton extends StatelessWidget {
  const NewChatButton({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return SizedBox.square(
      dimension: 64,
      child: FloatingActionButton(
        tooltip: 'New chat or group',
        backgroundColor: colors.accent,
        foregroundColor: colors.onAccent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        onPressed: () => _showMenu(context),
        child: const Icon(Icons.add_rounded, size: 30),
      ),
    );
  }

  Future<void> _showMenu(BuildContext context) async {
    final route = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => const _Menu(),
    );
    if (route != null && context.mounted) await context.push(route);
  }
}

class _Menu extends StatelessWidget {
  const _Menu();

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Semantics(
                header: true,
                child: Text(
                  'Start something new',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    color: colors.ink,
                  ),
                ),
              ),
            ),
            const _Option(
              Icons.qr_code_scanner,
              'Scan a code',
              'Your contact shows it to you',
              '/channels/join',
            ),
            const _Option(
              Icons.qr_code,
              'Show my code',
              'Your contact scans it',
              '/channels/create',
            ),
            Divider(height: 17, indent: 24, endIndent: 24, color: colors.line),
            const _Option(
              Icons.group_outlined,
              'New group',
              'With people you already chat with',
              '/groups/create',
            ),
          ],
        ),
      ),
    );
  }
}

class _Option extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String route;

  const _Option(this.icon, this.title, this.subtitle, this.route);

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return MergeSemantics(
      child: InkWell(
        onTap: () => Navigator.of(context).pop(route),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: colors.tint,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(icon, size: 26, color: colors.accent),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: colors.ink,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(fontSize: 14, color: colors.soft),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
