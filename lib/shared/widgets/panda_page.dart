import 'package:material_ui/material_ui.dart';
import 'package:redpanda/shared/app_theme.dart';

const pandaAsset = 'assets/panda.png';

/// The panda on orange above a sheet with [children], for the first start.
/// [notices] stand above the panda. Scrolls when it does not fit.
class PandaPage extends StatelessWidget {
  final List<Widget> notices;
  final List<Widget> children;

  const PandaPage({super.key, this.notices = const [], required this.children});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.welcomeOf(context);
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    return Theme(
      data: buildAppTheme(Theme.of(context).brightness, colors: colors),
      child: ColoredBox(
        color: colors.brand,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Smaller with a short page or large text.
            final panda = (constraints.maxHeight / scale * 0.34).clamp(
              72.0,
              254.0,
            );
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: IntrinsicHeight(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ...notices,
                      Expanded(
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Image.asset(
                              pandaAsset,
                              height: panda,
                              fit: BoxFit.contain,
                              excludeFromSemantics: true,
                            ),
                          ),
                        ),
                      ),
                      Material(
                        color: colors.sheet,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(32),
                        ),
                        child: SafeArea(
                          top: false,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(24, 30, 24, 24),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: children,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The big heading of a sheet.
class SheetTitle extends StatelessWidget {
  final String text;

  const SheetTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: Text(
        text,
        style: TextStyle(
          fontSize: 32,
          fontWeight: FontWeight.w600,
          height: 1.1,
          color: AppColors.of(context).ink,
        ),
      ),
    );
  }
}
