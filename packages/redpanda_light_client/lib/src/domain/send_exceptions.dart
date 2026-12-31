/// Typed failures for the send/register paths (MS02b).
///
/// The network worker sends the thrown object itself to the app isolate, so
/// these hold only fields that can cross: strings, numbers and lists of them.
library;

/// Status names a [DepositException] can carry, mirroring the proto Status
/// enum.
abstract final class DepositStatus {
  static const String badRequest = 'BAD_REQUEST';

  /// Of a picture piece: no route or connection now; nothing left.
  static const String noRoute = 'NO_ROUTE';

  /// Of a picture piece: the connection did not take it.
  static const String lost = 'LOST';
}

/// A message could not be deposited.
///
/// - [DepositStatus.badRequest] — item exceeds the per-item size limit
///   (64 KiB); retrying the same payload can never succeed.
/// - Any other value describes the failure (e.g. no route could be built);
///   retrying later may succeed.
class DepositException implements Exception {
  /// [DepositStatus.badRequest] or a description of the failure.
  final String statusName;

  DepositException(this.statusName);

  bool get isBadRequest => statusName == DepositStatus.badRequest;

  @override
  String toString() => 'DepositException($statusName)';
}

/// A RegisterOhRequest was rejected with RATE_LIMIT (max 5/min per
/// connection). Retry after backing off.
class RateLimitException implements Exception {
  @override
  String toString() => 'RateLimitException(RATE_LIMIT)';
}

/// A RegisterOhRequest was answered with any other status than OK; no mailbox
/// was created or renewed.
class RegistrationRejectedException implements Exception {
  /// Proto Status name, e.g. 'INVALID_SIGNATURE'.
  final String statusName;

  RegistrationRejectedException(this.statusName);

  @override
  String toString() => 'RegistrationRejectedException($statusName)';
}

/// A message of the comparison of words did not go out. With [encrypted]
/// false nothing was encrypted, so the ratchet has not moved.
class PairingSendException implements Exception {
  final String channelId;
  final String message;
  final bool encrypted;

  PairingSendException(this.channelId, this.message, {this.encrypted = false});

  @override
  String toString() => 'PairingSendException($channelId): $message';
}

/// A send could not be handed to the network because the channel's
/// counterpart OH mailbox id is not (yet) known.
///
/// T114: "counterpart" is the human on the other side of the conversation.
/// Everywhere else in this package "peer" means a full node, which is exactly
/// why this exception could not keep its old name (`UnknownPeerException`) —
/// it never had anything to do with node connectivity.
///
/// Without a counterpart OH, a direct-deposit FlaschenpostPut would have to carry an
/// empty oh_id. The node's legacy garlic-parsing fallback then misparses the
/// raw E2E-encrypted payload as a `GMAck` frame (every v4 payload starts with
/// byte 0x04, the ACK type id) and throws, silently dropping the message
/// instead of delivering or rejecting it (REDPANDAJ-2DR). So this exception
/// is thrown instead of ever sending that doomed packet — the message stays
/// (or is put back) in the app's pending/retry queue and is sent for real
/// once the counterpart OH becomes known (e.g. via the partner's next channel
/// activity) or a garlic route becomes available.
///
/// Thrown only before anything is encrypted: the outbox does not count such a
/// try.
class UnknownCounterpartException implements Exception {
  /// The channel whose partner OH mailbox id is not (yet) known.
  final String channelId;

  UnknownCounterpartException(this.channelId);

  @override
  String toString() => 'UnknownCounterpartException($channelId)';
}

/// A group key rotation does not fit one garlic packet (T236). Nothing was
/// changed or sent; the group stays on its current key epoch.
class GroupTooLargeException implements Exception {
  /// Members in the list the rotation was to carry.
  final int memberCount;

  GroupTooLargeException(this.memberCount);

  @override
  String toString() => 'GroupTooLargeException($memberCount members)';
}

/// The client holds no group of this id, so nothing was done. A [StateError],
/// as it was before it had a type of its own.
///
/// From `sendMessage` it also stands for a chat whose keys are not registered:
/// the client cannot tell the two apart for an id it holds nothing of.
class GroupNotRegisteredException extends StateError {
  final String groupId;

  GroupNotRegisteredException(this.groupId, super.message);
}

/// What is no chat message did not go out. With [encrypted] false nothing was
/// encrypted, so the ratchet has not moved; else it was encrypted and not
/// deposited.
sealed class QuietSendException implements Exception {
  final String channelId;
  final String message;
  final bool encrypted;

  /// Nothing of this chat is sent until a restart.
  final bool blocked;

  QuietSendException(
    this.channelId,
    this.message, {
    this.encrypted = false,
    this.blocked = false,
  });

  @override
  String toString() => '$runtimeType($channelId): $message';
}

/// A sign did not go out.
class SignSendException extends QuietSendException {
  SignSendException(
    super.channelId,
    super.message, {
    super.encrypted,
    super.blocked,
  });

  @override
  String toString() => 'SignSendException($channelId): $message';
}

/// A picture report did not go out.
class PictureReportSendException extends QuietSendException {
  PictureReportSendException(
    super.channelId,
    super.message, {
    super.encrypted,
    super.blocked,
  });

  @override
  String toString() => 'PictureReportSendException($channelId): $message';
}
