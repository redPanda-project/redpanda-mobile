import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/domain/message_way.dart';
import 'package:redpanda_light_client/src/domain/routing_ack.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';

/// One way of an attempt, for the receipt it asked for.
typedef WayRef = ({AttemptWays attempt, int index});

/// Collects the ways of one attempt while its copies are handed over, and
/// reports them before any result of theirs.
class AttemptWays {
  AttemptWays(this.channelId, this.messageIdHex, this._emit);

  final String channelId;
  final String messageIdHex;
  final void Function(StateUpdate) _emit;

  final String attemptId = crypto.random
      .bytes(16)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
  final int handedOverAtMs = DateTime.now().millisecondsSinceEpoch;

  final List<MessageWay> _ways = [];

  /// Whether a receipt of any copy said "stored".
  bool get stored => _stored;
  bool _stored = false;
  bool _sideStored = false;

  /// The mailbox the first copy found expired.
  String? lostMailbox;

  /// [lostMailbox], once a further copy is stored: nothing sends again.
  String? get deadEnd => _sideStored ? lostMailbox : null;

  /// Results which came before the ways were reported; null afterwards.
  List<MessageWayResult>? _early = [];

  /// Notes the copy [index] which went over [hopIds] to [mailboxId].
  /// [closed]: the last of them is the host; null if that cannot be told. A
  /// path whose last hop is [hostId] ends there in any case.
  void add({
    required int index,
    required String? entryId,
    required List<String> hopIds,
    required String mailboxId,
    required String? hostId,
    required bool? closed,
    required bool asksReceipt,
    bool viaReplyPath = false,
  }) {
    final ends = hopIds.lastOrNull == hostId && hostId != null ? true : closed;
    _ways.add(
      MessageWay(
        index: index,
        entryId: entryId,
        stationIds: ends == true
            ? hopIds.sublist(0, hopIds.length - 1)
            : hopIds,
        mailboxId: mailboxId,
        hostId: ends == true ? hopIds.last : hostId,
        endsAtHost: ends,
        asksReceipt: asksReceipt,
        viaReplyPath: viaReplyPath,
      ),
    );
  }

  /// Notes the one copy over a reply block of the contact. A block longer than
  /// [ownLength], the length of ours, ends at the host; of a shorter one only
  /// [hostId] can tell.
  void addReply({
    required String? entryId,
    required List<String> hopIds,
    required String mailboxId,
    required String? hostId,
    required int ownLength,
    required bool asksReceipt,
  }) => add(
    index: 0,
    entryId: entryId,
    hopIds: hopIds,
    mailboxId: mailboxId,
    hostId: hostId,
    closed: hopIds.length > ownLength ? true : null,
    asksReceipt: asksReceipt,
    viaReplyPath: true,
  );

  void result(int index, {int? status, int? serverTimeMs}) {
    _stored |= status == RoutingAck.statusStored;
    _sideStored |= index > 0 && status == RoutingAck.statusStored;
    final result = MessageWayResult(
      channelId: channelId,
      messageIdHex: messageIdHex,
      attemptId: attemptId,
      index: index,
      status: status,
      serverTimeMs: serverTimeMs,
      atMs: DateTime.now().millisecondsSinceEpoch,
    );
    final early = _early;
    early == null ? _emit(result) : early.add(result);
  }

  /// Reports the ways, if any copy left.
  void handedOver() {
    final early = _early;
    if (early == null || _ways.isEmpty) return;
    _early = null;
    _emit(
      MessageWaysUpdate(
        channelId: channelId,
        messageIdHex: messageIdHex,
        attemptId: attemptId,
        handedOverAtMs: handedOverAtMs,
        ways: List.of(_ways),
      ),
    );
    early.forEach(_emit);
  }
}
