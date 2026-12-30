import 'package:material_ui/material_ui.dart';
import 'package:redpanda/shared/app_theme.dart';

/// A row of the settings with its value at the right, or below the title
/// without the room.
class ValueRow extends StatelessWidget {
  final String title;
  final String value;
  final VoidCallback? onTap;

  const ValueRow({
    super.key,
    required this.title,
    required this.value,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) => ListTile(
    onTap: onTap,
    title: SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 14,
        children: [
          Text(title),
          Text(
            value,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: AppColors.of(context).soft,
            ),
          ),
        ],
      ),
    ),
  );
}
