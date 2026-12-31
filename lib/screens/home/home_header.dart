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

const _updateRequired = 'Update required';

/// Whether the crypto policy in effect leaves this release behind.
bool _outdated(WidgetRef ref) =>
    ref.watch(cryptoPolicyStatusProvider).value?.updateRequired ?? false;

/// The bar of the overview: the panda, the settings and the plus. It takes
/// over the title, and what there is to say, once the large title has scrolled
/// away.
class HomeBar extends ConsumerWidget {
  final bool collapsed;

  /// Whether there is anything a plus could add to.
  final bool plus;

  const HomeBar({super.key, required this.collapsed, required this.plus});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppColors.of(context);
    final state = [
      ?_connectionNotice(ref),
      if (_outdated(ref)) _updateRequired,
    ].join(' · ');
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
      titleSpacing: 4,
      // Smaller rather than cut where the bar is narrow.
      title: collapsed
          ? FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(header: true, child: const Text('Chats')),
                  if (state.isNotEmpty)
                    Text(
                      state,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                        color: colors.soft,
                      ),
                    ),
                ],
              ),
            )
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

/// The large title and, only when they matter, the state of the connection and
/// that of the app.
class HomeTitle extends ConsumerWidget {
  /// On the title alone, which the bar takes over from.
  final Key titleKey;

  const HomeTitle({super.key, required this.titleKey});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppColors.of(context);
    final outdated = _outdated(ref);
    final connection = _connectionNotice(ref);
    // The room a state line takes; what can be tapped of it reaches up into
    // the empty space beside the title.
    final slot = MediaQuery.textScalerOf(context).scale(14) * 1.5 + 8;
    final title = Semantics(
      key: titleKey,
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
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (connection == null)
            title
          else
            Stack(
              children: [
                // The whole width, or the line would wrap at that of the title.
                SizedBox(
                  width: double.infinity,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      title,
                      SizedBox(height: slot),
                    ],
                  ),
                ),
                Positioned(
                  left: 0,
                  bottom: 0,
                  right: 0,
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: _ConnectionLine(
                      connection,
                      label: 'Connection: $connection',
                      color: connection == 'Offline'
                          ? colors.soft
                          : colors.warn,
                      textColor: colors.soft,
                      alignment: Alignment.bottomLeft,
                    ),
                  ),
                ),
              ],
            ),
          // Not a button: there is no page which says more about it.
          if (outdated)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                _updateRequired,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: colors.warn,
                ),
              ),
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

  /// Where the words stand in the height which can be tapped.
  final Alignment alignment;

  const _ConnectionLine(
    this.text, {
    required this.label,
    required this.color,
    required this.textColor,
    this.alignment = Alignment.centerLeft,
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
          child: Align(
            alignment: alignment,
            widthFactor: 1,
            heightFactor: 1,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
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
        ),
      ),
    );
  }
}
