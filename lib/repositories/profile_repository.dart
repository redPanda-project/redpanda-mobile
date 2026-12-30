import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:uuid/uuid.dart';

const maxOwnNameCharacters = 16;

/// The member list of a group has to fit into one message.
const maxOwnNameBytes = 32;

/// [name] without surrounding blanks, cut by whole characters to the limits.
String limitOwnName(String name) {
  final result = StringBuffer();
  var bytes = 0;
  for (final character in name.trim().characters.take(maxOwnNameCharacters)) {
    bytes += utf8.encode(character).length;
    if (bytes > maxOwnNameBytes) break;
    result.write(character);
  }
  return result.toString().trimRight();
}

/// Spaces, line breaks and the like.
final _blanks = RegExp(r'[\t\n\v\f\r\u0085\p{Z}]+', unicode: true);

/// Control, direction and other characters which show nothing. The joiner,
/// the emoji selectors and the tags stay where they belong to an emoji.
final _unseen = RegExp(
  // the analyzer reads it without the unicode flag
  // ignore: valid_regexps
  r'(?<!\p{Extended_Pictographic}[\uFE0F\u{1F3FB}-\u{1F3FF}]*)\u200D'
  r'|\u200D(?!\p{Extended_Pictographic})'
  r'|(?<!\u{1F3F4}[\u{E0020}-\u{E007E}]*)[\u{E0020}-\u{E007F}]'
  r'|(?<!\p{Emoji})[\uFE0E\uFE0F]'
  r'|(?![\u200D\u{E0020}-\u{E007F}])[\p{Cc}\p{Cf}]'
  r'|[\p{Cs}\p{Co}\u034F\u115F\u1160\u17B4\u17B5\u180B-\u180F\u2065\u2800'
  r'\u3164\uFE00-\uFE0D\uFFA0\uFFF0-\uFFF8\uFFFC\uFFFE\uFFFF'
  r'\u{E0000}-\u{E001F}\u{E0080}-\u{E0FFF}]',
  unicode: true,
);

final _seen = RegExp(r'[\p{L}\p{N}\p{P}\p{S}]', unicode: true);

/// A name a contact gave itself, fit to be shown: nothing unseen, blanks
/// joined, the limits of the own name. Empty if nothing to read is left.
String cleanContactName(String name) {
  final cleaned = limitOwnName(
    name
        .replaceAll(_blanks, ' ')
        .replaceAll(_unseen, '')
        .replaceAll(RegExp(' {2,}'), ' '),
  );
  return _seen.hasMatch(cleaned) ? cleaned : '';
}

/// The name of the user of this device.
class ProfileRepository {
  final AppDatabase _db;

  ProfileRepository(this._db);

  SimpleSelectStatement<$UsersTable, User> get _user =>
      _db.select(_db.users)..limit(1);

  Future<String?> ownName() async => (await _user.getSingleOrNull())?.username;

  Stream<String?> watchOwnName() =>
      _user.watchSingleOrNull().map((user) => user?.username);

  Future<void> setOwnName(String name) => _db.transaction(() async {
    if (await _user.getSingleOrNull() == null) {
      await _db
          .into(_db.users)
          .insert(
            UsersCompanion.insert(uuid: const Uuid().v4(), username: name),
          );
    } else {
      await _db.update(_db.users).write(UsersCompanion(username: Value(name)));
    }
  });
}

final profileRepositoryProvider = Provider<ProfileRepository>(
  (ref) => ProfileRepository(ref.watch(dbProvider)),
);
