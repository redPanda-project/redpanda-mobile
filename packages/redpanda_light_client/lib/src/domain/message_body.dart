import 'package:redpanda_light_client/src/domain/picture_reference.dart';
import 'package:redpanda_light_client/src/domain/reaction.dart';

/// What a chat message says.
class MessageBody {
  final String text;

  /// Its picture; [text] is then the caption. 1:1 chats only.
  final PictureReference? picture;

  /// The id of the message this one answers, 32 lower case hex.
  final String? replyTo;

  /// Set: not a chat message. There is no [text], [picture] or [replyTo] then.
  final Reaction? reaction;

  const MessageBody({
    required this.text,
    this.picture,
    this.replyTo,
    this.reaction,
  });

  @override
  bool operator ==(Object other) =>
      other is MessageBody &&
      other.text == text &&
      other.picture == picture &&
      other.replyTo == replyTo &&
      other.reaction == reaction;

  @override
  int get hashCode => Object.hash(text, picture, replyTo, reaction);
}
