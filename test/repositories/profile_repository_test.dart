import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/repositories/profile_repository.dart';

import '../helpers/test_database.dart';

void main() {
  test('an own name is cut to 16 characters and 32 bytes, whole characters '
      'only', () {
    expect(limitOwnName('  Mia  '), 'Mia');
    expect(limitOwnName('a' * 20), 'a' * 16);
    expect(limitOwnName('ä' * 20), 'ä' * 16);
    expect(limitOwnName('€' * 16), '€' * 10);
    final cut = limitOwnName('👨‍👩‍👧‍👦👨‍👩‍👧‍👦');
    expect(cut, '👨‍👩‍👧‍👦');
    expect(utf8.encode(cut).length, 25);
  });

  test('a name of a contact loses what cannot be seen', () {
    const family = '👨\u200D👩\u200D👧';
    const cases = {
      '  Mia  ': 'Mia',
      'Mia\nMuster': 'Mia Muster',
      'Mia\r\n\t \u2028\u2029\u00A0Muster': 'Mia Muster',
      'M\u0000i\u0007a\u009F': 'Mia',
      '\u202EaiM\u202C': 'aiM',
      '\u2066Mia\u2069\u200E\u200F\u061C': 'Mia',
      'M\u200Bi\u00ADa\uFEFF\u2060': 'Mia',
      'Mi\u200Da': 'Mia',
      'a \u200B b': 'a b',
      '\u3164\u115F\u2800': '',
      '\u200B\n\u202E': '',
      '\uFE0F\u0301': '',
      'A\uFE0F': 'A',
      family: family,
      '🏳\uFE0F\u200D🌈': '🏳\uFE0F\u200D🌈',
      '👩🏽\u200D🚀': '👩🏽\u200D🚀',
      '❤\uFE0F': '❤\uFE0F',
      '🏴\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}':
          '🏴\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}',
      'x\u{E0041}y': 'xy',
      'Zoë 李 Ω': 'Zoë 李 Ω',
    };
    for (final MapEntry(key: name, value: cleaned) in cases.entries) {
      expect(cleanContactName(name), cleaned, reason: '${name.runes.toList()}');
    }
    expect(cleanContactName('\u200B${'a' * 20}'), 'a' * 16);
    expect(cleanContactName('€' * 16), '€' * 10);
  });

  test('the own name is set once and changed in place', () async {
    final db = createTestDatabase();
    addTearDown(db.close);
    final profile = ProfileRepository(db);
    expect(await profile.ownName(), isNull);
    await profile.setOwnName('Mia');
    await profile.setOwnName('Ben');
    expect(await profile.ownName(), 'Ben');
    expect(await db.select(db.users).get(), hasLength(1));
  });
}
