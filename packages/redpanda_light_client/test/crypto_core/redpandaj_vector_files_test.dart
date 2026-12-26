/// The vector files under `vectors/redpandaj/` are exactly the files listed in
/// the `README.md` there, each with the SHA-256 named in its table.
library;

import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:test/test.dart';

const _directory = 'test/crypto_core/vectors/redpandaj';

/// A table row: ``| `name.json` | `<sha256>` | `<commit>` |``.
final RegExp _row = RegExp(
  r'^\| `([^`]+\.json)` \| `([0-9a-f]{64})` \| `[0-9a-f]{40}` \|$',
  multiLine: true,
);

void main() {
  test('the vector files match the table in README.md', () {
    final listed = {
      for (final row in _row.allMatches(
        File('$_directory/README.md').readAsStringSync(),
      ))
        row[1]!: row[2]!,
    };
    final present = {
      for (final file in Directory(_directory).listSync().whereType<File>())
        if (file.path.endsWith('.json'))
          file.uri.pathSegments.last: sha256
              .convert(file.readAsBytesSync())
              .toString(),
    };
    expect(listed, isNotEmpty);
    expect(present, listed);
  });
}
