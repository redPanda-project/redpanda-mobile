/// The words for a failure reason of the client, as a screen shows it: the
/// detail of an `OhFetchStatus` or the error of a `LoopbackResult`. Those keep
/// their codes for logs and diagnostics.
String plainReason(String reason) {
  if (reason.startsWith('status ')) {
    return _statusReason(reason.substring('status '.length));
  }
  final late = RegExp(r'^not received within (\d+)s$').firstMatch(reason);
  if (late != null) {
    return 'The test message did not arrive within ${late[1]} s.';
  }
  if (reason.startsWith('deposit failed')) {
    return 'The test message could not be sent.';
  }
  if (reason.startsWith('error: ')) return 'Something went wrong. Try again.';
  return switch (reason) {
    'no active peer' ||
    'not connected to any node' => 'Not connected to a node.',
    'host node not connected' => 'Your mailbox node is not connected.',
    'host node not answering' => 'Your mailbox node is not answering.',
    'timeout' => 'The node did not answer in time.',
    'no own mailbox registered' => 'There is no own mailbox yet.',
    'channel keys not registered' => 'This chat is not ready yet.',
    'no route to own mailbox' => 'No way to your mailbox was found.',
    'network worker restarted' ||
    'no response from network worker' => 'The check did not run. Try again.',
    _ => _unexpected,
  };
}

const _unexpected = 'The node gave an unexpected answer.';

/// By the names of the status values a node answers with.
String _statusReason(String name) => switch (name) {
  'INVALID_SIGNATURE' ||
  'BAD_REQUEST' ||
  'OH_ID_MISMATCH' => 'The node did not accept the request.',
  'INVALID_TIMESTAMP' =>
    'The node did not accept the time. Check the clock of your phone.',
  'REPLAY' => 'The node had this request already.',
  'NOT_FOUND' => 'The node does not know this mailbox.',
  'RATE_LIMIT' => 'The node is busy. Try again later.',
  'QUOTA_EXCEEDED' => 'The mailbox is full.',
  _ => _unexpected,
};
