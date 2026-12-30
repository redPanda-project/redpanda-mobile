import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/services/field_diagnostics.dart';
import 'package:redpanda/shared/app_theme.dart';

/// T180: visible while field diagnostics send this device's identifiers to
/// Sentry. Nothing at all while they are off (or unavailable on this
/// network). Tapping opens the screen with the switch.
class FieldDiagnosticsIndicator extends ConsumerWidget {
  const FieldDiagnosticsIndicator({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Only the on/off edge: the provider also changes with every upload
    // count, and the home app bar must not rebuild for those.
    final on = ref.watch(
      fieldDiagnosticsProvider.select((s) => s.available && s.enabled),
    );
    if (!on) return const SizedBox.shrink();
    final colors = AppColors.of(context);
    return Tooltip(
      message: 'Diagnostics to Sentry are on',
      child: InkWell(
        key: const Key('field-diagnostics-indicator'),
        borderRadius: BorderRadius.circular(999),
        onTap: () => context.push('/settings'),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: colors.tint,
                border: Border.all(color: colors.warn),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.bug_report, size: 16, color: colors.warn),
                  const SizedBox(width: 4),
                  Text(
                    'DIAG',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: colors.warn,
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
