/// The sealed boxes of one group still to be sent.
library;

import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/crypto/group_record.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';

/// One sealed box for one member.
class GroupBox {
  final String recordId;
  final GroupMemberInfo recipient;
  final Uint8List box;
  final int epoch;

  /// Of a change made here: sent only once that change is stored.
  final bool own;

  /// A notice or a change passed on, given up after some attempts.
  final bool limited;
  int attempts;

  /// The state revision which first holds this box; 0 for a restored one.
  final int revision;

  GroupBox({
    required this.recordId,
    required this.recipient,
    required this.box,
    required this.epoch,
    this.own = false,
    this.limited = true,
    this.attempts = 0,
    this.revision = 0,
  });

  String get memberIdHex => recipient.memberIdHex;

  Map<String, Object?> toJson() => {
    'r': recordId,
    'm': groupMemberToJson(recipient),
    'box': HEX.encode(box),
    'e': epoch,
    'own': own,
    'limited': limited,
    'n': attempts,
  };

  factory GroupBox.fromJson(Map<String, dynamic> j) => GroupBox(
    recordId: j['r'] as String,
    recipient: groupMemberFromJson(j['m'] as Map<String, dynamic>),
    box: Uint8List.fromList(HEX.decode(j['box'] as String)),
    epoch: j['e'] as int,
    own: j['own'] as bool,
    limited: j['limited'] as bool,
    attempts: j['n'] as int,
  );
}

/// Keyed by record and member.
class GroupOutbox {
  static const int maxAttempts = 10;

  /// Own boxes which cannot ask for a confirmation.
  static const int maxUnackedSends = 3;
  static const int maxBoxes = 512;

  final Map<(String, String), GroupBox> _boxes = {};

  Iterable<GroupBox> get all => _boxes.values;

  /// Before the id of a lost change: the box of a notice about it.
  static const String lostPrefix = 'out:';

  void removeRecords(Set<String> ids) => _boxes.removeWhere(
    (_, b) => ids.contains(
      b.recordId.startsWith(lostPrefix)
          ? b.recordId.substring(lostPrefix.length)
          : b.recordId,
    ),
  );

  void put(GroupBox box) {
    _boxes[(box.recordId, box.memberIdHex)] = box;
    while (_boxes.length > maxBoxes) {
      final oldest = _boxes.values.where((b) => !b.own).firstOrNull;
      _boxes.remove(
        oldest == null
            ? _boxes.keys.first
            : (oldest.recordId, oldest.memberIdHex),
      );
    }
  }

  /// Own boxes of an earlier change which a newer one replaces.
  void removeOwnBefore(
    String recordId, {
    required bool Function(GroupBox) keep,
  }) => _boxes.removeWhere(
    (_, b) => b.own && !b.limited && b.recordId != recordId && !keep(b),
  );

  bool confirmed(String recordId, String memberIdHex) =>
      _boxes.remove((recordId, memberIdHex)) != null;

  /// One submission; [acked]: it asked for a confirmation. True if the box
  /// is given up.
  bool attempted(String recordId, String memberIdHex, {required bool acked}) {
    final box = _boxes[(recordId, memberIdHex)];
    if (box == null || !box.limited && acked) return false;
    box.attempts++;
    if (box.attempts < (box.limited ? maxAttempts : maxUnackedSends)) {
      return false;
    }
    _boxes.remove((recordId, memberIdHex));
    return true;
  }
}
