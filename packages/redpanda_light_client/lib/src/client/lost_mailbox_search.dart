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

  /// The chats to look up now; they stay due until [looked].
  List<String> takeDue() {
    final now = _elapsed();
    _open.removeWhere((_, search) => now - search.since >= givenUpAfter);
    return [
      for (final MapEntry(:key, :value) in _open.entries)
        if (now >= value.next) key,
    ];
  }

  /// A lookup of [channelId] went out: the next one waits longer.
  void looked(String channelId) {
    final search = _open[channelId];
    if (search == null) return;
    final doubled = search.pause * 2;
    final pause = doubled < longestPause ? doubled : longestPause;
    _open[channelId] = (
      since: search.since,
      next: _elapsed() + pause,
      pause: pause,
    );
  }
}
