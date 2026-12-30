import 'dart:typed_data';

import 'package:redpanda_light_client/src/generated/client/channel_message.pb.dart'
    as client_pb;

/// Whether the app of the sender is on screen; unspecified: not told.
enum SignPresence { unspecified, here, gone }

/// A sign between two contacts: whether the app is on screen, what was read.
/// Never a chat message and never acknowledged.
class Sign {
  /// The length of every id in a sign.
  static const int idLength = 16;

  /// The most read ids one sign carries.
  static const int maxRead = 64;

  /// The encoded length of every sign: just above the largest one (1174). It
  /// is odd while the other fields are even, so the padding always fits.
  static const int encodedLength = 1177;

  final SignPresence presence;

  /// An answer is wanted.
  final bool ask;

  /// The message id of the newest sign received from the other side.
  final Uint8List? lastSeen;

  /// Message ids which were on screen.
  final List<Uint8List> read;

  const Sign({
    this.presence = SignPresence.unspecified,
    this.ask = false,
    this.lastSeen,
    this.read = const [],
  });

  /// Takes what fits the limits and drops the rest.
  factory Sign.fromProto(client_pb.Sign pb) => Sign(
    presence: switch (pb.presence) {
      client_pb.Sign_Presence.HERE => SignPresence.here,
      client_pb.Sign_Presence.GONE => SignPresence.gone,
      _ => SignPresence.unspecified,
    },
    ask: pb.ask,
    lastSeen: pb.lastSeen.length == idLength
        ? Uint8List.fromList(pb.lastSeen)
        : null,
    read: [
      for (final id
          in pb.read.where((id) => id.length == idLength).take(maxRead))
        Uint8List.fromList(id),
    ],
  );

  /// Padded to [encodedLength]; ids of another length and more than
  /// [maxRead] are left out.
  client_pb.Sign toProto() {
    final pb = client_pb.Sign();
    if (presence != SignPresence.unspecified) {
      pb.presence = presence == SignPresence.here
          ? client_pb.Sign_Presence.HERE
          : client_pb.Sign_Presence.GONE;
    }
    if (ask) pb.ask = true;
    if (lastSeen?.length == idLength) pb.lastSeen = lastSeen!;
    pb.read.addAll(read.where((id) => id.length == idLength).take(maxRead));
    // Tag and length of the padding take 2 bytes, 3 from 128 bytes on.
    final gap = encodedLength - pb.writeToBuffer().length;
    pb.pad = Uint8List(gap - 2 < 128 ? gap - 2 : gap - 3);
    return pb;
  }
}
