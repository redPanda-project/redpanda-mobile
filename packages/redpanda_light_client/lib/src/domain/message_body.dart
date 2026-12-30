/// What a chat message says.
class MessageBody {
  final String text;

  const MessageBody({required this.text});

  @override
  bool operator ==(Object other) => other is MessageBody && other.text == text;

  @override
  int get hashCode => text.hashCode;
}
