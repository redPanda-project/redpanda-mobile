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
