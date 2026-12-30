import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda/shared/widgets/field_diagnostics_indicator.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// "Chats", the state of the connection and the way to the settings.
class HomeHeader extends ConsumerWidget {
  /// On the orange of the first start: no title, everything in the dark ink.
  final bool onBrand;

  const HomeHeader({super.key, this.onBrand = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppColors.of(context);
    final (dot, state) = switch (ref.watch(connectionStatusProvider).value) {
      ConnectionStatus.connected => (colors.online, 'Online'),
      ConnectionStatus.connecting || null => (colors.warn, 'Connecting…'),
      ConnectionStatus.offline ||
      ConnectionStatus.disconnected => (colors.soft, 'Offline'),
    };
    final ink = onBrand ? AppColors.light.ink : colors.ink;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: !onBrand && Theme.of(context).brightness == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Material(
        color: onBrand ? colors.brand : colors.header,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 10, 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!onBrand)
                        Semantics(
                          header: true,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Chats',
                              style: TextStyle(
                                fontSize: 32,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.8,
                                height: 1.15,
                                color: colors.ink,
                              ),
                            ),
                          ),
                        ),
                      Semantics(
                        button: true,
                        label: 'Connection: $state',
                        excludeSemantics: true,
                        onTap: () => context.push('/debug-stats'),
                        child: InkWell(
                          onTap: () => context.push('/debug-stats'),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              minHeight: 48,
                              minWidth: 96,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: onBrand ? ink : dot,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 7),
                                Flexible(
                                  child: Text(
                                    state,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                      color: onBrand ? ink : colors.soft,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const FieldDiagnosticsIndicator(),
                IconButton(
                  tooltip: 'Settings',
                  icon: Icon(Icons.tune, color: ink),
                  onPressed: () => context.push('/debug-stats'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
