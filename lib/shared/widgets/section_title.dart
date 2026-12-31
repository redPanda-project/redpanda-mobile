import 'package:material_ui/material_ui.dart';
import 'package:redpanda/shared/app_theme.dart';

/// The heading of one part of a page.
class SectionTitle extends StatelessWidget {
  final String text;

  const SectionTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: AppColors.of(context).accent,
        ),
      ),
    ),
  );
}

/// The height of a toolbar with a title of two lines. The app bar scales its
/// title up to 1.34 only.
double twoLineToolbarHeight(BuildContext context) =>
    MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.34).scale(56);
