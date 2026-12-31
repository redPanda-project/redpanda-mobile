import 'dart:math' show max;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/shared/app_theme.dart';

/// Back, the name with a line under it, both centred, and the menu. The bar is
/// clear: the light of the chat lies behind it.
class ChatHeader extends StatelessWidget implements PreferredSizeWidget {
  final String name;
  final String? status;

  /// Entries of the menu; no menu without any.
  final Map<String, VoidCallback> menu;

  /// Tapping the name.
  final VoidCallback? onTap;

  /// Room for the name and the line as they are laid out, see [heightFor].
  final double height;

  const ChatHeader({
    super.key,
    required this.name,
    this.status,
    this.menu = const {},
    this.onTap,
    required this.height,
  });

  /// Back and the menu are as wide, so that the name stands in the middle.
  static const _side = 48.0;
  static const _gap = 4.0;
  static const _statusLines = 3;

  /// A bar does not scale its title further than this.
  static const _maxScale = 1.34;

  static TextScaler _scaler(BuildContext context) =>
      MediaQuery.textScalerOf(context).clamp(maxScaleFactor: _maxScale);

  static TextStyle _style(BuildContext context, double size, FontWeight w) =>
      Theme.of(context).textTheme.bodyMedium!.copyWith(
        fontSize: size,
        fontWeight: w,
        height: 1.3,
        letterSpacing: 0,
        color: AppColors.of(context).ink,
      );

  static TextStyle _nameStyle(BuildContext context) =>
      _style(context, 17, FontWeight.w600);

  static TextStyle _statusStyle(BuildContext context) =>
      _style(context, 13, FontWeight.w400);

  /// What the texts need at the width and font of this phone.
  static double heightFor(BuildContext context, String? status) {
    final width = MediaQuery.sizeOf(context).width - 2 * (_side + _gap);
    double heightOf(String text, TextStyle style, int lines) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: _scaler(context),
        maxLines: lines,
      )..layout(maxWidth: max(0, width));
      final height = painter.height;
      painter.dispose();
      return height;
    }

    final texts =
        heightOf('A', _nameStyle(context), 1) +
        (status == null
            ? 0
            : heightOf(status, _statusStyle(context), _statusLines));
    return max(56, texts + 12);
  }

  @override
  Size get preferredSize => Size.fromHeight(height);

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    // The one [heightFor] measured with.
    final scaler = _scaler(context);
    return AppBar(
      toolbarHeight: height,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      shape: const Border(),
      // A clear bar does not tell how bright it is.
      systemOverlayStyle: Theme.of(context).brightness == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      centerTitle: true,
      titleSpacing: _gap,
      leadingWidth: _side,
      leading: IconButton(
        tooltip: 'Back',
        color: colors.ink,
        icon: const Icon(Icons.arrow_back_ios_new, size: 22),
        onPressed: () => Navigator.of(context).maybePop(),
      ),
      title: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: 48,
            minWidth: double.infinity,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textScaler: scaler,
                style: _nameStyle(context),
              ),
              if (status != null)
                Text(
                  status!,
                  textAlign: TextAlign.center,
                  maxLines: _statusLines,
                  overflow: TextOverflow.ellipsis,
                  textScaler: scaler,
                  style: _statusStyle(context),
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (menu.isEmpty)
          const SizedBox(width: _side)
        else
          SizedBox(
            width: _side,
            child: PopupMenuButton<String>(
              tooltip: 'More',
              icon: Icon(Icons.more_vert, color: colors.ink),
              onSelected: (entry) => menu[entry]?.call(),
              itemBuilder: (context) => [
                for (final entry in menu.keys)
                  PopupMenuItem(value: entry, child: Text(entry)),
              ],
            ),
          ),
      ],
    );
  }
}
