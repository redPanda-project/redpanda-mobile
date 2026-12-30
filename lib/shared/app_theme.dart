import 'package:material_ui/material_ui.dart';

/// Every colour of the app, light and dark. Read it with [AppColors.of].
@immutable
class AppColors extends ThemeExtension<AppColors> {
  final Color bg;
  final Color ink;
  final Color soft;
  final Color line;
  final Color tint;
  final Color accent;
  final Color onAccent;
  final Color mine;
  final Color theirs;
  final Color warn;

  /// States of a check: working, limited, needing attention.
  final Color ok;
  final Color attention;
  final Color error;
  final Color header;
  final Color wall;
  final Color sheet;
  final Color online;

  /// The ticks of a read message, on the own bubble.
  final Color read;
  final Color brand;
  final Color strip;
  final Color onStrip;
  final Color onStripSoft;

  /// The action of a snack bar.
  final Color onStripAction;
  final Color handle;
  final Color switchOff;

  const AppColors({
    required this.bg,
    required this.ink,
    required this.soft,
    required this.line,
    required this.tint,
    required this.accent,
    required this.onAccent,
    required this.mine,
    required this.theirs,
    required this.warn,
    required this.ok,
    required this.attention,
    required this.error,
    required this.header,
    required this.wall,
    required this.sheet,
    required this.online,
    required this.read,
    required this.strip,
    this.brand = const Color(0xFFFF9150),
    this.onStrip = const Color(0xFFFFFFFF),
    this.onStripSoft = const Color(0xFFEBDDD4),
    this.onStripAction = const Color(0xFFFF9150),
    this.handle = const Color(0xFFD9CBC2),
    this.switchOff = const Color(0xFF8F7F75),
  });

  static const light = AppColors(
    bg: Color(0xFFFFFFFF),
    ink: Color(0xFF1B120E),
    soft: Color(0xFF6E5C53),
    line: Color(0xFFF0E5DE),
    tint: Color(0xFFFFEFE4),
    accent: Color(0xFFC2410C),
    onAccent: Color(0xFFFFFFFF),
    mine: Color(0xFFFFD9C2),
    theirs: Color(0xFFFFFFFF),
    warn: Color(0xFF9A3B00),
    ok: Color(0xFF1E6B45),
    attention: Color(0xFF7A5900),
    error: Color(0xFFB3261E),
    header: Color(0xFFFFEFE4),
    wall: Color(0xFFFAF5F1),
    sheet: Color(0xFFFFFFFF),
    online: Color(0xFF23794F),
    read: Color(0xFF1565C0),
    strip: Color(0xFF1B120E),
  );

  static const dark = AppColors(
    bg: Color(0xFF17110E),
    ink: Color(0xFFF8EFE9),
    soft: Color(0xFFBDABA0),
    line: Color(0xFF2E241F),
    tint: Color(0xFF2B1F18),
    accent: Color(0xFFFF8A4C),
    onAccent: Color(0xFF1B120E),
    mine: Color(0xFF7A3413),
    theirs: Color(0xFF2A211C),
    warn: Color(0xFFFFB48A),
    ok: Color(0xFF6FD3A0),
    attention: Color(0xFFF5C451),
    error: Color(0xFFFF8A80),
    header: Color(0xFF271B15),
    wall: Color(0xFF17110E),
    sheet: Color(0xFF17110E),
    online: Color(0xFF2E9E6B),
    read: Color(0xFF8AC4FF),
    // Pale: a dark strip would hardly show on the dark pages.
    strip: Color(0xFFFFEFE4),
    onStrip: Color(0xFF1B120E),
    onStripSoft: Color(0xFF6E5C53),
    onStripAction: Color(0xFFC2410C),
  );

  /// Backgrounds of the initial of a chat, with white on them.
  static const contacts = [
    Color(0xFFB5451B),
    Color(0xFF8A6410),
    Color(0xFF2F6F6A),
    Color(0xFF7A4B73),
    Color(0xFF4F6B32),
    Color(0xFF3F5F86),
    Color(0xFF6B5A50),
  ];
  static const onContact = Color(0xFFFFFFFF);

  /// The scan page, dark in both modes.
  static const scanBackground = Color(0xFF241A15);
  static const scanBox = Color(0xFF3A2C25);
  static const onScanSoft = Color(0xFFD9C6BA);

  /// The colours of the theme in effect; by brightness where a page is shown
  /// without [buildAppTheme].
  static AppColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<AppColors>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  /// The app has these two sets only, so nothing is changed field by field.
  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(AppColors? other, double t) =>
      other == null || t < 0.5 ? this : other;
}

/// The theme of the app. It names no font: the phone's own one is used.
ThemeData buildAppTheme(Brightness brightness) {
  final c = brightness == Brightness.dark ? AppColors.dark : AppColors.light;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: AppColors.light.accent,
        brightness: brightness,
      ).copyWith(
        primary: c.accent,
        onPrimary: c.onAccent,
        primaryContainer: c.tint,
        onPrimaryContainer: c.ink,
        secondary: c.accent,
        onSecondary: c.onAccent,
        secondaryContainer: c.tint,
        onSecondaryContainer: c.ink,
        surface: c.bg,
        onSurface: c.ink,
        onSurfaceVariant: c.soft,
        surfaceContainerLowest: c.bg,
        surfaceContainerLow: c.sheet,
        surfaceContainer: c.sheet,
        surfaceContainerHigh: c.tint,
        surfaceContainerHighest: c.tint,
        outlineVariant: c.line,
        error: c.error,
        onError: c.bg,
        inverseSurface: c.strip,
        onInverseSurface: c.onStrip,
        inversePrimary: c.onStripAction,
      );
  const minTarget = Size(48, 48);
  RoundedRectangleBorder rounded(double radius) =>
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));
  // Styles handed to a component theme replace the ones of the text theme:
  // built from it, they keep the font of the phone.
  final text = ThemeData(useMaterial3: true, colorScheme: scheme).textTheme;
  final titleStyle = text.titleLarge!.copyWith(
    color: c.ink,
    fontSize: 22,
    fontWeight: FontWeight.w700,
  );
  Color faded(Color color, Set<WidgetState> states) =>
      states.contains(WidgetState.disabled)
      ? color.withValues(alpha: 0.38)
      : color;
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    extensions: [c],
    scaffoldBackgroundColor: c.bg,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    appBarTheme: AppBarTheme(
      backgroundColor: c.header,
      foregroundColor: c.ink,
      titleTextStyle: titleStyle,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.tint,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(999),
        borderSide: BorderSide.none,
      ),
    ),
    cardTheme: CardThemeData(elevation: 0, color: c.tint, shape: rounded(22)),
    listTileTheme: ListTileThemeData(shape: rounded(18)),
    // FilledButton.tonal takes the secondary container, the tint.
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 56),
        shape: rounded(20),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        textStyle: text.labelLarge!.copyWith(
          fontSize: 17,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: minTarget),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(minimumSize: minTarget),
    ),
    // The dark page and sheet colour are the same: menus take the lighter one.
    popupMenuTheme: PopupMenuThemeData(
      color: c.theirs,
      surfaceTintColor: Colors.transparent,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.sheet,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      showDragHandle: true,
      dragHandleColor: c.handle,
      dragHandleSize: const Size(40, 4),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.sheet,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: titleStyle,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: c.strip,
      contentTextStyle: text.bodyMedium!.copyWith(
        color: c.onStrip,
        fontSize: 15,
      ),
      actionTextColor: c.onStripAction,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => faded(Colors.white, states),
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => faded(
          states.contains(WidgetState.selected) ? c.accent : c.switchOff,
          states,
        ),
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
  );
}
