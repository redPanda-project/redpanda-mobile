import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/screens/home/new_menu.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda/shared/widgets/field_diagnostics_indicator.dart';
import 'package:redpanda/shared/widgets/panda_page.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// What there is to say about the connection; nothing while all is well.
String? _connectionNotice(WidgetRef ref) =>
    switch (ref.watch(connectionStatusProvider).value) {
      ConnectionStatus.connected => null,
      ConnectionStatus.connecting || null => 'Connecting…',
      ConnectionStatus.offline || ConnectionStatus.disconnected => 'Offline',
    };

/// The bar of the overview: the panda, the settings and the plus. It takes
/// over the title once the large one below it has scrolled away.
class HomeBar extends StatelessWidget {
  final bool collapsed;

  /// Whether there is anything a plus could add to.
  final bool plus;

  const HomeBar({super.key, required this.collapsed, required this.plus});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return SliverAppBar(
      pinned: true,
      automaticallyImplyLeading: false,
      shape: collapsed ? null : const Border(),
      leadingWidth: 16 + 37,
      leading: const Padding(
        padding: EdgeInsets.only(left: 16),
        child: Center(
          child: Image(
            image: AssetImage(pandaAsset),
            width: 37,
            height: 28,
            fit: BoxFit.contain,
            excludeFromSemantics: true,
          ),
        ),
      ),
      centerTitle: true,
      title: collapsed
          ? Semantics(header: true, child: const Text('Chats'))
          : null,
      actions: [
        const FieldDiagnosticsIndicator(),
        IconButton(
          tooltip: 'Settings',
          icon: Icon(Icons.tune, color: colors.accent),
          onPressed: () => context.push('/settings'),
        ),
        if (plus) const NewChatButton(),
        const SizedBox(width: 4),
      ],
    );
  }
}

/// The large title and, only when it matters, the state of the connection.
class HomeTitle extends ConsumerWidget {
  const HomeTitle({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppColors.of(context);
    final outdated =
        ref.watch(cryptoPolicyStatusProvider).value?.updateRequired ?? false;
    final connection = _connectionNotice(ref);
    final notice = outdated ? 'Update required' : connection;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'Chats',
                style: TextStyle(
                  fontSize: 34,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                  color: colors.ink,
                ),
              ),
            ),
          ),
          if (notice != null)
            _ConnectionLine(
              notice,
              label: outdated ? notice : 'Connection: $notice',
              color: outdated || notice == 'Connecting…'
                  ? colors.warn
                  : colors.soft,
              textColor: colors.soft,
            ),
        ],
      ),
    );
  }
}

/// The head of the overview before there is any chat, on the orange of the
/// first start.
class FirstContactHeader extends ConsumerWidget {
  const FirstContactHeader({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ink = AppColors.welcomeLight.ink;
    final notice = _connectionNotice(ref);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Material(
        color: AppColors.of(context).brand,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 10, 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: notice == null
                      ? const SizedBox.shrink()
                      : Align(
                          alignment: Alignment.centerLeft,
                          child: _ConnectionLine(
                            notice,
                            label: 'Connection: $notice',
                            color: ink,
                            textColor: ink,
                          ),
                        ),
                ),
                const FieldDiagnosticsIndicator(),
                IconButton(
                  tooltip: 'Settings',
                  icon: Icon(Icons.tune, color: ink),
                  onPressed: () => context.push('/settings'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A dot and a few words, leading to the network page.
class _ConnectionLine extends StatelessWidget {
  final String text;
  final String label;
  final Color color;
  final Color textColor;

  const _ConnectionLine(
    this.text, {
    required this.label,
    required this.color,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    void open() => context.push('/network');
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: open,
      child: InkWell(
        onTap: open,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 96),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  text,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: textColor,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
