import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/domain/aurora_look.dart';
import 'package:redpanda/domain/pairing_record.dart';
import 'package:redpanda/shared/providers.dart';

/// Which of `AuroraLook.palettes` the light of each chat has, by conversation
/// id; a chat without words has no entry.
///
/// One query for all chats. It runs again with every write to a chat, and a
/// record is decoded only when its column has changed.
final chatLightsProvider = StreamProvider<Map<String, int>>((ref) {
  final db = ref.watch(dbProvider);
  final channels = db.channels;
  final query = db.selectOnly(channels)
    ..addColumns([channels.conversationId, channels.pairing])
    ..where(channels.pairing.isNotNull());
  var known = <String, int?>{};
  return query
      .watch()
      .map((rows) {
        final seen = <String, int?>{};
        final lights = <String, int>{};
        for (final row in rows) {
          final column = row.read(channels.pairing)!;
          final palette = seen[column] = known.containsKey(column)
              ? known[column]
              : _paletteOf(column);
          if (palette != null) {
            lights[row.read(channels.conversationId)!] = palette;
          }
        }
        known = seen;
        return lights;
      })
      .distinct(mapEquals);
});

int? _paletteOf(String column) {
  try {
    final light = PairingRecord.fromColumn(column).state.result?.light;
    return light == null
        ? null
        : AuroraLook.palettes.indexOf(AuroraLook.from(light).palette);
  } on FormatException {
    return null;
  }
}
