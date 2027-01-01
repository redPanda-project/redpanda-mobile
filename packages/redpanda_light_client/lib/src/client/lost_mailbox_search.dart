/// The chats whose contact is looked up again and again: the first copy of a
/// message met an expired mailbox while a further copy was stored, so the app
/// sends nothing again and nothing else would repeat the search. In memory
/// only, a restart forgets it.
class LostMailboxSearch {
  LostMailboxSearch(this._elapsed);

  static const Duration firstPause = Duration(seconds: 30);
  static const Duration longestPause = Duration(minutes: 30);

  /// As long as a mailbox keeps the message.
  static const Duration givenUpAfter = Duration(days: 7);

  final Duration Function() _elapsed;
  final _open = <String, ({Duration since, Duration next, Duration pause})>{};

  /// A search of [channelId] which is open keeps its pauses.
  void open(String channelId) {
    final now = _elapsed();
    final known = _open[channelId];
    _open[channelId] = (
      since: now,
      next: known?.next ?? now + firstPause,
      pause: known?.pause ?? firstPause,
    );
  }

  void close(String channelId) => _open.remove(channelId);

  /// The chats to look up now.
  List<String> takeDue() {
    final now = _elapsed();
    _open.removeWhere((_, search) => now - search.since >= givenUpAfter);
    final due = <String>[];
    for (final MapEntry(:key, :value) in _open.entries.toList()) {
      if (now < value.next) continue;
      final doubled = value.pause * 2;
      final pause = doubled < longestPause ? doubled : longestPause;
      _open[key] = (since: value.since, next: now + pause, pause: pause);
      due.add(key);
    }
    return due;
  }
}
