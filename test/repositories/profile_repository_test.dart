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
