import 'package:material_ui/material_ui.dart';

/// Every colour of the app, light and dark. Read it with [AppColors.of].
@immutable
class AppColors extends ThemeExtension<AppColors> {
  final Color bg;
  final Color ink;
  final Color soft;
  final Color line;

  /// Fields and the little that is set apart from the ground.
  final Color fill;

  /// Text fields, which also stand in sheets and dialogs.
  final Color field;
  final Color accent;
  final Color onAccent;
  final Color mine;
  final Color onMine;
  final Color theirs;
  final Color warn;

  /// States of a check: working, limited, needing attention.
  final Color ok;
  final Color attention;
  final Color error;

  /// Sheets, dialogs: lighter than a black ground.
  final Color sheet;
  final Color online;

  /// The ticks of a read message.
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
    required this.fill,
    required this.field,
    required this.accent,
    required this.onAccent,
    required this.mine,
    required this.onMine,
    required this.theirs,
    required this.warn,
    required this.ok,
    required this.attention,
    required this.error,
    required this.sheet,
    required this.online,
    required this.read,
    required this.strip,
    required this.onStrip,
    required this.onStripSoft,
    required this.onStripAction,
    required this.handle,
    required this.switchOff,
    this.brand = const Color(0xFFFF9150),
  });

  static const light = AppColors(
    bg: Color(0xFFFFFFFF),
    ink: Color(0xFF000000),
    soft: Color(0xFF66666B),
    line: Color(0xFFE2E2E7),
    fill: Color(0xFFF0F0F4),
    field: Color(0xFFF0F0F4),
    accent: Color(0xFFC2410C),
    onAccent: Color(0xFFFFFFFF),
    mine: Color(0xFFC2410C),
    onMine: Color(0xFFFFFFFF),
    theirs: Color(0xFFEBEBEF),
    warn: Color(0xFFA33A00),
    ok: Color(0xFF1E6B45),
    attention: Color(0xFF7A5900),
    error: Color(0xFFB3261E),
    sheet: Color(0xFFFFFFFF),
    online: Color(0xFF23794F),
    read: Color(0xFF0A5FD0),
    strip: Color(0xFF1C1C1F),
    onStrip: Color(0xFFFFFFFF),
    onStripSoft: Color(0xFFD1D1D6),
    onStripAction: Color(0xFFFF9559),
    handle: Color(0xFFC7C7CC),
    switchOff: Color(0xFF8E8E93),
  );

  static const dark = AppColors(
    bg: Color(0xFF000000),
    ink: Color(0xFFFFFFFF),
    soft: Color(0xFFA0A0A8),
    line: Color(0xFF2A2A2D),
    fill: Color(0xFF1C1C1F),
    field: Color(0xFF262629),
    accent: Color(0xFFFF9559),
    onAccent: Color(0xFF000000),
    mine: Color(0xFFB23E0E),
    onMine: Color(0xFFFFFFFF),
    theirs: Color(0xFF262629),
    warn: Color(0xFFFFB48A),
    ok: Color(0xFF6FD3A0),
    attention: Color(0xFFF5C451),
    error: Color(0xFFFF8A80),
    sheet: Color(0xFF1C1C1F),
    online: Color(0xFF2E9E6B),
    read: Color(0xFF6FB2FF),
    // Pale: a dark strip would hardly show on the dark pages.
    strip: Color(0xFFF0F0F4),
    onStrip: Color(0xFF000000),
    onStripSoft: Color(0xFF55555A),
    onStripAction: Color(0xFFC2410C),
    handle: Color(0xFF55555A),
    switchOff: Color(0xFF8E8E93),
  );

  /// The first start and the comparison of words keep the warm colours.
  static const welcomeLight = AppColors(
    bg: Color(0xFFFFFFFF),
    ink: Color(0xFF1B120E),
    soft: Color(0xFF6E5C53),
    line: Color(0xFFF0E5DE),
    fill: Color(0xFFFFEFE4),
    field: Color(0xFFFFEFE4),
    accent: Color(0xFFC2410C),
    onAccent: Color(0xFFFFFFFF),
    mine: Color(0xFFFFD9C2),
    onMine: Color(0xFF1B120E),
    theirs: Color(0xFFFFFFFF),
    warn: Color(0xFF9A3B00),
    ok: Color(0xFF1E6B45),
    attention: Color(0xFF7A5900),
    error: Color(0xFFB3261E),
    sheet: Color(0xFFFFFFFF),
    online: Color(0xFF23794F),
    read: Color(0xFF1565C0),
    strip: Color(0xFF1B120E),
    onStrip: Color(0xFFFFFFFF),
    onStripSoft: Color(0xFFEBDDD4),
    onStripAction: Color(0xFFFF9150),
    handle: Color(0xFFD9CBC2),
    switchOff: Color(0xFF8F7F75),
  );

  static const welcomeDark = AppColors(
    bg: Color(0xFF17110E),
    ink: Color(0xFFF8EFE9),
    soft: Color(0xFFBDABA0),
    line: Color(0xFF2E241F),
    fill: Color(0xFF2B1F18),
    field: Color(0xFF2B1F18),
    accent: Color(0xFFFF8A4C),
    onAccent: Color(0xFF1B120E),
    mine: Color(0xFF7A3413),
    onMine: Color(0xFFF8EFE9),
    theirs: Color(0xFF2A211C),
    warn: Color(0xFFFFB48A),
    ok: Color(0xFF6FD3A0),
    attention: Color(0xFFF5C451),
    error: Color(0xFFFF8A80),
    sheet: Color(0xFF17110E),
    online: Color(0xFF2E9E6B),
    read: Color(0xFF8AC4FF),
    strip: Color(0xFFFFEFE4),
    onStrip: Color(0xFF1B120E),
    onStripSoft: Color(0xFF6E5C53),
    onStripAction: Color(0xFFC2410C),
    handle: Color(0xFFD9CBC2),
    switchOff: Color(0xFF8F7F75),
  );

  /// The gradients of the chat pictures, top and bottom, with white on them:
  /// one per light, in the order of `AuroraLook.palettes`. White has 3:1 from a
  /// third below the top on.
  static const contacts = <(Color, Color)>[
    (Color(0xFF4DB383), Color(0xFF1F7A50)), // green
    (Color(0xFFC97BC0), Color(0xFF8E3F86)), // magenta
    (Color(0xFF8AA3B5), Color(0xFF506B80)), // ice
    (Color(0xFFD09B38), Color(0xFF9A6A0E)), // gold
    (Color(0xFFDB7A7A), Color(0xFFA83A42)), // dark red
    (Color(0xFF7C95E6), Color(0xFF3F59B8)), // blue
  ];
  static const onContact = Color(0xFFFFFFFF);

  /// The scan page, dark in both modes.
  static const scanBackground = Color(0xFF000000);
  static const scanBox = Color(0xFF1C1C1F);
  static const onScanSoft = Color(0xFFA0A0A8);

  /// The colours of the theme in effect; by brightness where a page is shown
  /// without [buildAppTheme].
  static AppColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<AppColors>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  /// The warm set of the pages on orange.
  static AppColors welcomeOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? welcomeDark
      : welcomeLight;

  /// The app has these sets only, so nothing is changed field by field.
  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(AppColors? other, double t) =>
      other == null || t < 0.5 ? this : other;
}

/// The theme of the app, in [colors] where it is not the set of [brightness].
/// It names no font: the phone's own one is used. [systemBackGesture] tells that
/// the system itself takes a drag from the edge of the screen as "back".
ThemeData buildAppTheme(
  Brightness brightness, {
  AppColors? colors,
  bool systemBackGesture = false,
}) {
  final c =
      colors ??
      (brightness == Brightness.dark ? AppColors.dark : AppColors.light);
  // The pages on orange keep their bars and outlines.
  final warm =
      identical(c, AppColors.welcomeLight) ||
      identical(c, AppColors.welcomeDark);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: AppColors.light.accent,
        brightness: brightness,
      ).copyWith(
        primary: c.accent,
        onPrimary: c.onAccent,
        primaryContainer: c.fill,
        onPrimaryContainer: c.ink,
        secondary: c.accent,
        onSecondary: c.onAccent,
        secondaryContainer: c.fill,
        onSecondaryContainer: c.ink,
        surface: c.bg,
        onSurface: c.ink,
        onSurfaceVariant: c.soft,
        surfaceContainerLowest: c.bg,
        surfaceContainerLow: c.sheet,
        surfaceContainer: c.sheet,
        surfaceContainerHigh: c.fill,
        surfaceContainerHighest: c.fill,
        outline: warm ? null : c.soft,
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
  final transitions = const PageTransitionsTheme().builders;
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    extensions: [c],
    // Where Android has no edge gesture of its own, pages slide as on the
    // iPhone and are dragged back from the left edge. Beside the gesture such a
    // drag could go back twice, so there the look stays Android's. The builder
    // for iOS is taken from the defaults: material_ui does not export it.
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        ...transitions,
        if (!systemBackGesture)
          TargetPlatform.android: transitions[TargetPlatform.iOS]!,
      },
    ),
    scaffoldBackgroundColor: c.bg,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    appBarTheme: AppBarTheme(
      backgroundColor: c.bg,
      foregroundColor: c.ink,
      titleTextStyle: warm
          ? titleStyle
          : titleStyle.copyWith(fontSize: 17, fontWeight: FontWeight.w600),
      centerTitle: warm ? null : true,
      shape: warm
          ? null
          : Border(bottom: BorderSide(color: c.line, width: 0.5)),
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
    dividerTheme: DividerThemeData(color: c.line, thickness: 0.5),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.field,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(999),
        borderSide: BorderSide.none,
      ),
    ),
    cardTheme: CardThemeData(elevation: 0, color: c.fill, shape: rounded(22)),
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
    // Lighter than the dark ground, so that menus stand out.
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
