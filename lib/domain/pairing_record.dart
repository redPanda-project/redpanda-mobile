import 'dart:convert';

import 'package:redpanda_light_client/redpanda_light_client.dart';

/// What `Channels.pairing` holds: the state of the comparison of words, the
/// sends made for it and whether the user has compared.
class PairingRecord {
  final PairingState state;

  /// How often a message of the comparison was encrypted.
  final int sends;
  final DateTime? sentAt;
  final bool compared;

  /// When the user compared; null in records written before it was kept.
  final DateTime? comparedAt;

  const PairingRecord({
    required this.state,
    this.sends = 0,
    this.sentAt,
    this.compared = false,
    this.comparedAt,
  });

  /// The record of a new chat; [isCreator] is the side which showed the code.
  factory PairingRecord.initial(
    String conversationId, {
    required bool isCreator,
  }) => PairingRecord(
    state: isCreator
        ? PairingState.creator(conversationId)
        : PairingState.joiner(conversationId),
  );

  String toColumn() => jsonEncode(<String, dynamic>{
    'state': state.toJson(),
    'sends': sends,
    'sentAt': sentAt?.millisecondsSinceEpoch,
    'compared': compared,
    if (comparedAt != null) 'comparedAt': comparedAt!.millisecondsSinceEpoch,
  });

  /// Throws [FormatException] on anything [toColumn] did not write.
  factory PairingRecord.fromColumn(String column) {
    const malformed = FormatException('malformed pairing record');
    final Object? map = jsonDecode(column);
    if (map is! Map<String, dynamic>) throw malformed;
    final state = map['state'];
    final sends = map['sends'];
    final sentAt = map['sentAt'];
    final compared = map['compared'];
    final comparedAt = map['comparedAt'];
    if (state is! String ||
        sends is! int ||
        (sentAt != null && sentAt is! int) ||
        compared is! bool ||
        (comparedAt != null && comparedAt is! int)) {
      throw malformed;
    }
    return PairingRecord(
      state: PairingState.fromJson(state),
      sends: sends,
      sentAt: sentAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(sentAt as int),
      compared: compared,
      comparedAt: comparedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(comparedAt as int),
    );
  }
}

/// No two repeated sends of a chat are closer together.
const pairingMinGap = Duration(seconds: 10);

/// The longest wait between two repeats.
const pairingMaxDelay = Duration(days: 1);

/// After this many sends only a sign of life of the contact brings another.
/// Every send takes a step of the ratchet chain, which may not run too far
/// ahead of what the contact has seen.
const pairingSendCap = 30;

/// The wait after the [sends]th send: doubling from [pairingMinGap].
Duration pairingDelay(int sends) {
  var delay = pairingMinGap;
  for (var i = 1; i < sends && delay < pairingMaxDelay; i++) {
    delay *= 2;
  }
  return delay < pairingMaxDelay ? delay : pairingMaxDelay;
}

/// The longest rest after sends which encrypted nothing.
const pairingMaxRest = Duration(hours: 1);

/// The rest after the [failures]th such send in a row.
Duration pairingRest(int failures) {
  final delay = pairingDelay(failures);
  return delay < pairingMaxRest ? delay : pairingMaxRest;
}

/// Whether an unfinished comparison is to send its message again.
bool pairingSendDue({
  required int sends,
  required DateTime? sentAt,
  required DateTime now,
  required bool signOfLife,
}) {
  if (sentAt == null) return true;
  final since = now.difference(sentAt);
  // a clock set back must not hold it up
  if (since.isNegative) return true;
  if (since < pairingMinGap) return false;
  if (signOfLife) return true;
  return sends < pairingSendCap && since >= pairingDelay(sends);
}
