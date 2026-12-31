import 'package:redpanda_light_client/redpanda_light_client.dart'
    show ReactionKind;

/// The reactions there are, in the order they are shown, each with its sign
/// and what it is called aloud.
const reactionChoices = <ReactionKind, ({String sign, String name})>{
  ReactionKind.thumbsUp: (sign: '👍', name: 'Thumbs up'),
  ReactionKind.heart: (sign: '❤\uFE0F', name: 'Heart'),
  ReactionKind.laugh: (sign: '😂', name: 'Laughing'),
  ReactionKind.surprised: (sign: '😮', name: 'Surprised'),
  ReactionKind.sad: (sign: '😢', name: 'Sad'),
  ReactionKind.thanks: (sign: '🙏', name: 'Thanks'),
};

/// The reactions to a message as read aloud, from how many gave each kind.
String spokenReactions(Map<ReactionKind, int> counts) {
  final said = [
    for (final MapEntry(key: kind, value: choice) in reactionChoices.entries)
      if (counts[kind] case final count?)
        '${count > 1 ? '$count ' : ''}${choice.name.toLowerCase()}',
  ];
  return 'Reactions: ${said.join(', ')}';
}
