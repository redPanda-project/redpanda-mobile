import 'package:redpanda_light_client/src/domain/picture_reference.dart';

/// What a chat message says.
class MessageBody {
  final String text;

  /// Its picture; [text] is then the caption. 1:1 chats only.
  final PictureReference? picture;

  const MessageBody({required this.text, this.picture});

  @override
  bool operator ==(Object other) =>
      other is MessageBody && other.text == text && other.picture == picture;

  @override
  int get hashCode => Object.hash(text, picture);
}
