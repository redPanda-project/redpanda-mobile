import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/domain/aurora_look.dart';
import 'package:redpanda/shared/app_theme.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance();
  final y = b.computeLuminance();
  return (max(x, y) + 0.05) / (min(x, y) + 0.05);
}

void main() {
  test('the styles of the component themes keep the font of the phone', () {
    for (final brightness in Brightness.values) {
      final theme = buildAppTheme(brightness);
      final family = theme.textTheme.bodyLarge!.fontFamily;
      expect(family, isNotNull);
      expect(theme.appBarTheme.titleTextStyle!.fontFamily, family);
      expect(theme.dialogTheme.titleTextStyle!.fontFamily, family);
      expect(theme.snackBarTheme.contentTextStyle!.fontFamily, family);
      expect(
        theme.filledButtonTheme.style!.textStyle!.resolve({})!.fontFamily,
        family,
      );
    }
  });

  for (final (name, c) in [
    ('light', AppColors.light),
    ('dark', AppColors.dark),
  ]) {
    test('$name: every text pair reaches 4.5:1', () {
      final pairs = <String, (Color, List<Color>)>{
        'ink': (c.ink, [c.bg, c.fill, c.field, c.theirs, c.sheet]),
        'soft': (c.soft, [c.bg, c.fill, c.theirs, c.sheet]),
        'accent': (c.accent, [c.bg, c.fill, c.sheet]),
        'onAccent': (c.onAccent, [c.accent]),
        'onMine': (c.onMine, [c.mine]),
        'warn': (c.warn, [c.bg, c.fill, c.theirs, c.sheet]),
        'read': (c.read, [c.bg]),
        'ok': (c.ok, [c.bg, c.fill, c.sheet]),
        'attention': (c.attention, [c.bg, c.fill, c.sheet]),
        'error': (c.error, [c.bg, c.fill, c.sheet]),
        'onStrip': (c.onStrip, [c.strip]),
        'onStripSoft': (c.onStripSoft, [c.strip]),
        'onStripAction': (c.onStripAction, [c.strip]),
      };
      for (final MapEntry(:key, value: (text, backgrounds)) in pairs.entries) {
        for (final (i, background) in backgrounds.indexed) {
          expect(
            _contrast(text, background),
            greaterThanOrEqualTo(4.5),
            reason: '$key on background $i',
          );
        }
      }
    });

    test('$name: the strip stands out from the pages below it', () {
      for (final (i, page) in [c.bg, c.fill, c.theirs, c.sheet].indexed) {
        expect(
          _contrast(c.strip, page),
          greaterThanOrEqualTo(3),
          reason: 'page $i',
        );
      }
      final theme = buildAppTheme(
        name == 'dark' ? Brightness.dark : Brightness.light,
      );
      expect(
        _contrast(
          theme.snackBarTheme.actionTextColor!,
          theme.snackBarTheme.backgroundColor!,
        ),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('$name: the online dot and the switches reach 3:1', () {
      expect(_contrast(c.online, c.bg), greaterThanOrEqualTo(3));
      expect(_contrast(c.switchOff, c.bg), greaterThanOrEqualTo(3));
      expect(_contrast(c.accent, c.bg), greaterThanOrEqualTo(3));
    });

    test('$name: the theme carries these colours', () {
      final theme = buildAppTheme(
        name == 'dark' ? Brightness.dark : Brightness.light,
      );
      expect(theme.extension<AppColors>(), same(c));
      expect(theme.colorScheme.surface, c.bg);
    });
  }

  test('sheets, menus and fields stand out from the dark ground', () {
    const c = AppColors.dark;
    final theme = buildAppTheme(Brightness.dark);
    // Little on black, but more than nearly black.
    expect(
      _contrast(theme.bottomSheetTheme.backgroundColor!, c.bg),
      greaterThanOrEqualTo(1.2),
    );
    expect(
      _contrast(theme.dialogTheme.backgroundColor!, c.bg),
      greaterThanOrEqualTo(1.2),
    );
    expect(
      _contrast(theme.popupMenuTheme.color!, c.bg),
      greaterThanOrEqualTo(1.3),
    );
    expect(
      _contrast(theme.inputDecorationTheme.fillColor!, c.sheet),
      greaterThanOrEqualTo(1.1),
    );
  });

  test('the pages on orange keep their outlines and bars', () {
    for (final (brightness, colors) in [
      (Brightness.light, AppColors.welcomeLight),
      (Brightness.dark, AppColors.welcomeDark),
    ]) {
      final theme = buildAppTheme(brightness, colors: colors);
      expect(
        theme.colorScheme.outline,
        ColorScheme.fromSeed(
          seedColor: AppColors.light.accent,
          brightness: brightness,
        ).outline,
      );
      expect(theme.appBarTheme.shape, isNull);
    }
  });

  test('every bar has its title in the middle', () {
    for (final brightness in Brightness.values) {
      expect(buildAppTheme(brightness).appBarTheme.centerTitle, isTrue);
    }
  });

  test(
    'every light has its gradient, with white at 3:1 where the letter is',
    () {
      expect(AppColors.contacts, hasLength(AuroraLook.palettes.length));
      for (final (top, bottom) in AppColors.contacts) {
        for (final at in [0.33, 0.5]) {
          expect(
            _contrast(AppColors.onContact, Color.lerp(top, bottom, at)!),
            greaterThanOrEqualTo(3),
            reason: '$top $bottom at $at',
          );
        }
      }
    },
  );
}
