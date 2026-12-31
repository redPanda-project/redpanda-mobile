import 'dart:typed_data';

import 'package:redpanda_light_client/src/generated/client/channel_message.pb.dart'
    as client_pb;

/// What somebody says to a message; [none] takes it back.
/// The app stores the index: only append.
enum ReactionKind { none, thumbsUp, heart, laugh, surprised, sad, thanks }

/// A reaction to one message. Never a chat message.
class Reaction {
  /// The length of a message id.
  static const int idLength = 16;

  static final RegExp _idHex = RegExp(r'^[0-9a-f]{32}$');

  /// Whether [id] is a message id: 32 lower case hex.
  static bool isMessageId(String id) => _idHex.hasMatch(id);

  /// The message id it is about; null if the reaction is unusable.
  final String? target;

  /// Null if the reaction is unusable.
  final ReactionKind? kind;

  const Reaction({
    required String this.target,
    required ReactionKind this.kind,
  });

  /// One which came but says nothing this app knows.
  const Reaction.unusable() : target = null, kind = null;

  bool get isUsable => target != null;

  static const Map<client_pb.Reaction_Kind, ReactionKind> _kinds = {
    client_pb.Reaction_Kind.NONE: ReactionKind.none,
    client_pb.Reaction_Kind.THUMBS_UP: ReactionKind.thumbsUp,
    client_pb.Reaction_Kind.HEART: ReactionKind.heart,
    client_pb.Reaction_Kind.LAUGH: ReactionKind.laugh,
    client_pb.Reaction_Kind.SURPRISED: ReactionKind.surprised,
    client_pb.Reaction_Kind.SAD: ReactionKind.sad,
    client_pb.Reaction_Kind.THANKS: ReactionKind.thanks,
  };

  factory Reaction.fromProto(client_pb.Reaction pb) {
    final kind = _kinds[pb.kind];
    if (kind == null || pb.target.length != idLength) {
      return const Reaction.unusable();
    }
    return Reaction(
      target: [
        for (final byte in pb.target) byte.toRadixString(16).padLeft(2, '0'),
      ].join(),
      kind: kind,
    );
  }

  /// An unusable one, or a [target] which is no id, stays unusable.
  client_pb.Reaction toProto() {
    final pb = client_pb.Reaction();
    final id = target;
    if (id == null || !isMessageId(id)) return pb;
    pb.target = Uint8List.fromList([
      for (var i = 0; i < id.length; i += 2)
        int.parse(id.substring(i, i + 2), radix: 16),
    ]);
    pb.kind = _kinds.entries.firstWhere((e) => e.value == kind).key;
    return pb;
  }

  @override
  bool operator ==(Object other) =>
      other is Reaction && other.target == target && other.kind == kind;

  @override
  int get hashCode => Object.hash(target, kind);
}
