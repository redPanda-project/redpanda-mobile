/// Everything one device keeps of one group: keys, records, intents and the
/// sealed boxes still to be sent. No sockets and no timers; the caller says
/// what time it is and moves the bytes.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_control.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/group_history.dart';
import 'package:redpanda_light_client/src/crypto/group_intents.dart';
import 'package:redpanda_light_client/src/crypto/group_lines.dart';
import 'package:redpanda_light_client/src/crypto/group_outbox.dart';
import 'package:redpanda_light_client/src/crypto/group_view.dart';
import 'package:redpanda_light_client/src/crypto/group_wire.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'package:redpanda_light_client/src/logging/logger.dart';

export 'package:redpanda_light_client/src/crypto/group_lines.dart';
export 'package:redpanda_light_client/src/crypto/group_outbox.dart';

/// The largest sealed box that goes out at all, and with a confirmation.
typedef GroupBudgets = ({int plain, int acked});

enum GroupReceipt { applied, known, dropped }

enum GroupIntentOutcome { made, nothingToDo, lastAdmin, tooLarge }

class GroupLedger {
  static const int maxWaiting = 32;
  static const int maxDropped = 1024;

  /// Boxes held for the changes of one admin of somebody else.
  static const int maxBoxesPerSigner = 2 * maxGroupMembers;

  final String groupId;
  final String myMemberIdHex;
  final Uint8List _signSeed;
  final Uint8List _x25519Priv;
  final GroupCryptoSession session;
  final GroupHistory history;
  final GroupIntents intents;
  final GroupOutbox _outbox = GroupOutbox();
  final GroupView _view;
  String _headId;

  /// Records whose keys went, with the time: never to be added again.
  final Map<String, int> _dropped = {};

  /// `lost change:member` already told.
  final Set<String> _told = {};

  /// Records under which a message was sent: their boxes go out even if
  /// they lose, or nobody could read it.
  final Set<String> _used = {};

  /// Notices whose signer is not known here yet, as received.
  final List<String> _early = [];
  static const int maxEarly = 16;

  /// Counted up by the caller for every state it hands out to be stored.
  int revision = 0;

  /// How long a change is in force before who still writes under an older one
  /// counts as behind.
  static const int behindAfterMs = 10 * 60 * 1000;

  /// A losing change which came this long after the winning one is read only
  /// from who is in the list in force; what others wrote under it waits.
  static const int lateAfterMs = 60 * 60 * 1000;

  final Set<String> _behind = {};
  bool _leaveConfirmed = false;
  bool _leftDone = false;

  /// Lines of renames which came as messages, the latest last. Not stored:
  /// the app keeps the lines it was given.
  final List<GroupChangeLine> _renames = [];
  static const int maxRenames = 16;

  Future<void> _pending = Future.value();

  /// Counted for tests.
  int boxesSealed = 0;

  GroupLedger._(
    this.groupId,
    this.myMemberIdHex,
    this._signSeed,
    this._x25519Priv,
    this.session,
    this.history,
    this.intents,
    this._view,
  ) : _headId = history.head.id;

  /// From what the app has stored. Without a readable `ledger` part the
  /// registered list is the base, so that the keys are kept.
  factory GroupLedger.open(GroupRegistration r, {required int nowMs}) {
    var session = GroupCryptoSession.empty(r.groupId);
    Map<String, dynamic>? stored;
    final json = r.cryptoStateJson;
    if (json != null) {
      try {
        session = GroupCryptoSession.fromJson(r.groupId, json);
        stored =
            (jsonDecode(json) as Map<String, dynamic>)['ledger']
                as Map<String, dynamic>?;
      } catch (_) {
        // Unreadable keys start empty, an unreadable ledger part from the base.
      }
    }
    GroupLedger make(
      GroupHistory history,
      GroupIntents intents,
      List<GroupMemberInfo> members,
      String label,
    ) => GroupLedger._(
      r.groupId,
      r.myMemberIdHex,
      Uint8List.fromList(r.mySignSeed),
      Uint8List.fromList(r.myX25519Priv),
      session,
      history,
      intents,
      GroupView(r.myMemberIdHex, members, label),
    );
    if (stored != null) {
      try {
        final ledger = make(
          GroupHistory.fromJson(stored['history'] as Map<String, dynamic>),
          GroupIntents.fromJson(stored['intents'] as Map<String, dynamic>),
          [
            for (final m in stored['members'] as List)
              groupMemberFromJson(m as Map<String, dynamic>),
          ],
          stored['label'] as String,
        );
        for (final b in stored['boxes'] as List) {
          ledger._outbox.put(GroupBox.fromJson(b as Map<String, dynamic>));
        }
        for (final e in (stored['mailed'] as Map<String, dynamic>).entries) {
          final [epoch, record, counter] = e.value as List;
          ledger._view.mailed[e.key] = (
            epoch as int,
            record as String,
            counter as int,
          );
        }
        ledger._dropped.addAll((stored['dropped'] as Map).cast<String, int>());
        ledger._told.addAll((stored['told'] as List).cast<String>());
        ledger._used.addAll((stored['used'] as List).cast<String>());
        ledger._early.addAll((stored['early'] as List).cast<String>());
        ledger._headId = stored['head'] as String;
        ledger.revision = stored['rev'] as int? ?? 0;
        ledger._behind.addAll((stored['behind'] as List? ?? []).cast<String>());
        ledger._leaveConfirmed = stored['leaving'] == true;
        ledger._leftDone = stored['left'] == true;
        return ledger;
      } catch (_) {
        // Fall through to the base.
      }
    }
    final epoch = session.hasEpoch ? session.epoch : r.keyEpoch;
    final base = GroupRecord(
      id: session.recordId ?? 'base:$epoch',
      epoch: epoch,
      members: List.of(r.members),
      name: r.label,
      receivedAtMs: nowMs,
    );
    final ledger = make(
      GroupHistory(r.groupId, r.myMemberIdHex, base),
      GroupIntents(),
      List.of(r.members),
      r.label,
    );
    // A message may have gone out under it: a later change must not take the
    // boxes along.
    if (r.pendingRotations.isNotEmpty) ledger._used.add(base.id);
    for (final MapEntry(key: id, value: box) in r.pendingRotations.entries) {
      final member = r.members.where((m) => m.memberIdHex == id).firstOrNull;
      if (member == null) continue;
      ledger._outbox.put(
        GroupBox(
          recordId: base.id,
          recipient: member,
          box: Uint8List.fromList(box),
          epoch: epoch,
          own: true,
          limited: false,
        ),
      );
    }
    return ledger;
  }

  /// The revision a stored state carries; 0 without one.
  static int revisionOf(String? json) {
    try {
      final ledger = (jsonDecode(json!) as Map<String, dynamic>)['ledger'];
      return (ledger as Map<String, dynamic>)['rev'] as int;
    } catch (_) {
      return 0;
    }
  }

  /// Nothing beyond what the app stores in its own columns: one admin
  /// throughout, nothing queued, no notice to send.
  bool get _plain =>
      intents.queued.isEmpty &&
      _early.isEmpty &&
      history.waiting.isEmpty &&
      !_leftDone &&
      !_leaveConfirmed &&
      history.records.every(
        (r) => !r.isNotice && r.parentId == null && r.adminIds.length <= 1,
      ) &&
      _outbox.all.every(
        (b) => b.own && !b.limited && b.recordId == history.head.id,
      );

  /// The session with everything else under `ledger`; the session alone, as
  /// ever, while [_plain]. Key material.
  String toJson() => _plain
      ? session.toJson(byEpoch: true)
      : jsonEncode({
          ...jsonDecode(session.toJson()) as Map<String, dynamic>,
          'ledger': {
            'history': history.toJson(),
            'intents': intents.toJson(),
            'members': _view.members.map(groupMemberToJson).toList(),
            'label': _view.label,
            'head': _headId,
            'boxes': [for (final b in _outbox.all) b.toJson()],
            'mailed': {
              for (final e in _view.mailed.entries)
                e.key: [e.value.$1, e.value.$2, e.value.$3],
            },
            'dropped': _dropped,
            'told': _told.toList(),
            'used': _used.toList(),
            'early': _early,
            'rev': revision,
            'behind': _behind.toList(),
            'leaving': _leaveConfirmed,
            'left': _leftDone,
          },
        });

  // ---------------------------------------------------------------- view

  List<GroupMemberInfo> get members => List.unmodifiable(_view.members);
  String get label => _view.label;
  int get epoch => history.head.epoch;
  String get headId => history.head.id;

  bool get isOut {
    final head = history.head;
    // The list as registered is not judged.
    return head.isNotice ||
        !head.id.startsWith('base:') && !head.lists(myMemberIdHex);
  }

  bool get isAdmin => !isOut && history.head.adminIds.contains(myMemberIdHex);

  bool get severalAdmins => history.head.adminIds.length > 1;

  /// The own leave has reached another admin and nothing came against it, or
  /// there was nobody to tell.
  bool get leftDone => _leftDone && (isOut || history.head.members.length <= 1);

  /// The own leave was asked for and is not through.
  bool get leaving {
    if (leftDone) return false;
    final head = history.head;
    return intents.queued.any((i) => i is LeaveIntent) ||
        head.signerIdHex == myMemberIdHex && !head.lists(myMemberIdHex);
  }

  /// After a successful fetch of the own group mailbox. True if [leftDone]
  /// came of it.
  bool fetched() {
    if (_leftDone || !_leaveConfirmed || !isOut) return false;
    return _leftDone = true;
  }

  /// Members whose last message came under an older change than the one in
  /// force for a while.
  Set<String> get behind => {
    for (final m in _view.members)
      if (_behind.contains(m.memberIdHex)) m.memberIdHex,
  };

  /// With several admins, now or in a change still held, an epoch can have
  /// two sets of keys.
  bool get _siblingPossible => history.records.any(
    (r) => history.isValid(r.id) && r.adminIds.length > 1,
  );

  // ------------------------------------------------------------- changes

  /// The number of the request, which the answer names. Throws
  /// [ArgumentError], see [checkIntent].
  int request(GroupIntent intent) {
    checkIntent(intent);
    return intents.add(intent);
  }

  /// A change to [members] and [name] now. Throws like a key rotation.
  Future<void> change(
    List<GroupMemberInfo> members,
    String name, {
    required GroupBudgets Function() budgets,
    required int nowMs,
    Future<void> Function()? sealedForTesting,
  }) {
    final at = headId;
    return _synchronized(() async {
      // Of two changes asked for at once, the second was meant for an older list.
      if (headId != at) throw StateError('the group has changed meanwhile');
      if (!isAdmin) throw StateError('only a group admin can rotate the key');
      if (members.length > maxGroupMembers) {
        throw ArgumentError.value(members.length, 'members', 'too many');
      }
      if (!members.any((m) => m.memberIdHex == myMemberIdHex)) {
        throw ArgumentError.value(members, 'members', 'must include the admin');
      }
      if (!members.any((m) => m.isAdmin)) {
        throw ArgumentError.value(members, 'members', 'no admin would remain');
      }
      if (_namesTwice(members)) {
        throw ArgumentError.value(members, 'members', 'a member twice');
      }
      await _make(members, name, budgets, nowMs, sealed0: sealedForTesting);
    });
  }

  /// Carries out the queued intents, one change each. Each answer ends with
  /// the number of its request. One which cannot be put into a change is
  /// dropped.
  Future<List<(GroupIntent, GroupIntentOutcome, int)>> workIntents({
    required GroupBudgets Function() budgets,
    required int nowMs,
  }) => _synchronized(() async {
    final results = <(GroupIntent, GroupIntentOutcome, int)>[];
    // Each at most once per call: what loses at once waits for the next.
    for (var left = intents.queued.length; left > 0; left--) {
      if (intents.queued.isEmpty) break;
      final intent = intents.queued.first;
      final request = intents.firstRequest!;
      final head = history.head;
      if (intent is LeaveIntent &&
          head.members.length == 1 &&
          head.lists(myMemberIdHex)) {
        intents.drop();
        _leftDone = true;
        results.add((intent, GroupIntentOutcome.made, request));
        continue;
      }
      // On the name in force here, which a message may have changed.
      final next = isOut
          ? null
          : applyIntent(_live(head), intent, myMemberIdHex);
      var outcome = GroupIntentOutcome.made;
      if (next == null) {
        intents.drop();
        outcome = !(isAdmin && _wouldOrphan(intent))
            ? GroupIntentOutcome.nothingToDo
            // Naming a successor would not help where no change fits.
            : intent is LeaveIntent && !await _handOverFits(budgets)
            ? GroupIntentOutcome.tooLarge
            : GroupIntentOutcome.lastAdmin;
      } else {
        try {
          if (next.members.length > maxGroupMembers) {
            throw GroupTooLargeException(next.members.length);
          }
          final id = await _make(
            next.members,
            next.name,
            budgets,
            nowMs,
            done: true,
          );
          results.add((intent, outcome, request));
          if (headId != id) break;
          continue;
        } on GroupTooLargeException {
          intents.drop();
          outcome = GroupIntentOutcome.tooLarge;
        } on FormatException catch (e) {
          if (intents.firstRequest != request) {
            // Made, but not finished: the answers so far still go out.
            if (results.isEmpty) rethrow;
            RpLog.info('GroupLedger: group $groupId not settled: $e');
            break;
          }
          intents.drop();
          outcome = GroupIntentOutcome.nothingToDo;
        } on ArgumentError catch (e) {
          if (intents.firstRequest != request) {
            // Made, but not finished: the answers so far still go out.
            if (results.isEmpty) rethrow;
            RpLog.info('GroupLedger: group $groupId not settled: $e');
            break;
          }
          intents.drop();
          outcome = GroupIntentOutcome.nothingToDo;
        } catch (e) {
          // The changes made so far stand: their answers still go out.
          if (results.isEmpty) rethrow;
          RpLog.info('GroupLedger: group $groupId not changed: $e');
          break;
        }
      }
      results.add((intent, outcome, request));
    }
    return results;
  });

  /// Whether a change making another member admin still fits, without which a
  /// sole admin cannot hand the group over.
  Future<bool> handOverFits(GroupBudgets Function() budgets) =>
      _synchronized(() => _handOverFits(budgets));

  /// Measures only: one box of the shortest form such a change can take, which
  /// every member's box is as long as. Nothing is drawn from the group.
  Future<bool> _handOverFits(GroupBudgets Function() budgets) async {
    final head = _live(history.head);
    for (final m in head.members) {
      if (!usableX25519Pub(m.x25519PubHex)) continue;
      final next = applyIntent(
        head,
        GroupIntent.setAdmin(m.memberIdHex, true),
        myMemberIdHex,
      );
      if (next == null) continue;
      if (next.members.length > maxGroupMembers) return false;
      final wire = _withoutEndpoints(_sealable(next.members));
      final signed = await _sign(
        _rotation(
          wire,
          next.name,
          Uint8List(GroupCryptoSession.secretLength),
          history.highestEpoch + 1,
        ),
      );
      final one = wire.firstWhere((w) => w.memberIdHex == m.memberIdHex);
      final box = (await _sealFor(signed, [one]))[one.memberIdHex]!;
      // Never more than the plain size, see [_seal].
      return box.length <= budgets().plain;
    }
    return false;
  }

  /// Who cannot be sealed to is left out, or no change would ever go out.
  List<GroupMemberInfo> _sealable(List<GroupMemberInfo> list) => [
    for (final m in list)
      if (usableX25519Pub(m.x25519PubHex)) _view.forRotation(m),
  ];

  /// The own entry keeps its endpoint.
  List<GroupMemberInfo> _withoutEndpoints(List<GroupMemberInfo> members) => [
    for (final m in members)
      m.memberIdHex == myMemberIdHex ? m : GroupView.withoutEndpoint(m),
  ];

  /// Whether a change on the head has to name it.
  bool get _namesParent {
    final parent = history.head;
    return !parent.id.startsWith('base:') &&
        (parent.adminIds.length > 1 || parent.parentId != null);
  }

  Uint8List _rotation(
    List<GroupMemberInfo> wire,
    String name,
    Uint8List secret,
    int epoch,
  ) => GroupControl.rotation(
    KeyRotation(
      groupSecret: secret,
      keyEpoch: epoch,
      members: wire,
      groupName: name,
      parentId: _namesParent ? history.head.id : null,
      signerIdHex: wire.any((m) => m.memberIdHex == myMemberIdHex)
          ? null
          : myMemberIdHex,
    ),
  ).encode();

  static bool _namesTwice(List<GroupMemberInfo> members) =>
      {for (final m in members) m.memberIdHex}.length != members.length;

  GroupRecord _live(GroupRecord head) => head.isNotice
      ? head
      : GroupRecord(
          id: head.id,
          parentId: head.parentId,
          signerIdHex: head.signerIdHex,
          epoch: head.epoch,
          members: head.members,
          name: _view.label,
          receivedAtMs: head.receivedAtMs,
        );

  bool _wouldOrphan(GroupIntent intent) {
    final admins = history.head.adminIds;
    bool only(String id) => admins.length == 1 && admins.contains(id);
    return switch (intent) {
      LeaveIntent() => only(myMemberIdHex),
      RemoveMemberIntent(:final memberIdHex) => only(memberIdHex),
      SetAdminIntent(:final memberIdHex, admin: false) => only(memberIdHex),
      _ => false,
    };
  }

  /// A change to [list] and [name] in boxes which fit, nothing stored yet.
  /// Throws [GroupTooLargeException] where none do.
  Future<
    ({
      List<GroupMemberInfo> members,
      List<GroupMemberInfo> wire,
      Uint8List secret,
      int epoch,
      bool named,
      Uint8List control,
      Map<String, Uint8List> boxes,
      int plain,
    })
  >
  _seal(
    List<GroupMemberInfo> list,
    String name,
    GroupBudgets Function() budgets,
  ) async {
    var members = _sealable(list);
    final secret = crypto.random.bytes(GroupCryptoSession.secretLength);
    final epoch = history.highestEpoch + 1;
    final named = _namesParent;
    var wire = members;
    Future<(Uint8List, Uint8List, Map<String, Uint8List>)> seal() async {
      final control = _rotation(wire, name, secret, epoch);
      final signed = await _sign(control);
      return (control, signed, await _sealFor(signed, wire));
    }

    bool fits(Map<String, Uint8List> boxes, int budget) =>
        boxes.values.every((b) => b.length <= budget);
    var sealed = await seal();
    final (:plain, :acked) = budgets();
    if (!fits(sealed.$3, acked)) {
      final full = wire;
      wire = _withoutEndpoints(members);
      final shorter = await seal();
      if (fits(shorter.$3, acked) || !fits(sealed.$3, plain)) {
        sealed = shorter;
      } else {
        wire = full;
      }
      if (!fits(sealed.$3, plain)) {
        throw GroupTooLargeException(members.length);
      }
    }
    final (control, _, boxes) = sealed;
    return (
      members: members,
      wire: wire,
      secret: secret,
      epoch: epoch,
      named: named,
      control: control,
      boxes: boxes,
      plain: plain,
    );
  }

  /// The draws are those of a key rotation so far: the secret, then one box
  /// per listed member, again without endpoints if too large; notices last.
  Future<String> _make(
    List<GroupMemberInfo> list,
    String name,
    GroupBudgets Function() budgets,
    int nowMs, {
    bool done = false,
    Future<void> Function()? sealed0,
  }) async {
    final parent = history.head;
    final (:members, :wire, :secret, :epoch, :named, :control, :boxes, :plain) =
        await _seal(list, name, budgets);
    await sealed0?.call();
    final id = GroupRecord.idOf(groupId, control);

    final removed = [
      for (final m in parent.members)
        if (m.memberIdHex != myMemberIdHex &&
            usableX25519Pub(m.x25519PubHex) &&
            !wire.any((w) => w.memberIdHex == m.memberIdHex))
          _view.known(m),
    ];
    final notices = <String, Uint8List>{};
    if (removed.isNotEmpty) {
      final signed = await _sign(
        GroupControl.notice(
          RemovalNotice(
            keyEpoch: epoch,
            // A snapshot from the database has no id of its own on the wire.
            parentId: parent.id.startsWith('base:')
                ? GroupRecord.idOf(groupId, utf8.encode(parent.id))
                : parent.id,
            changeId: id,
          ),
        ).encode(),
      );
      notices.addAll(await _sealFor(signed, removed));
    }

    await session.addKeys(id, epoch, secret, [
      for (final m in members) m.memberIdHex,
    ]);
    history.add(
      GroupRecord(
        id: id,
        parentId: named ? parent.id : null,
        signerIdHex: myMemberIdHex,
        epoch: epoch,
        members: wire,
        name: name,
        receivedAtMs: nowMs,
      ),
    );
    if (done) intents.done(id);
    if (!named && history.record(id)!.adminIds.length <= 1) {
      // But not those a message went out under, if they can be sent at all.
      _outbox.removeOwnBefore(
        id,
        keep: (b) => _used.contains(b.recordId) && b.box.length <= plain,
      );
    }
    for (final m in [...wire, ...removed]) {
      final box = boxes[m.memberIdHex] ?? notices[m.memberIdHex];
      if (box == null) continue;
      _outbox.put(
        GroupBox(
          recordId: id,
          recipient: m,
          box: box,
          epoch: epoch,
          own: true,
          limited: notices.containsKey(m.memberIdHex),
          revision: revision + 1,
        ),
      );
    }
    // The own list keeps its endpoints, whatever was left out on the wire.
    await _settle(nowMs, made: (id, members));
    return id;
  }

  Future<Uint8List> _sign(Uint8List control) =>
      signGroupControl(control, signSeed: _signSeed, groupId: groupId);

  Future<Map<String, Uint8List>> _sealFor(
    Uint8List signed,
    Iterable<GroupMemberInfo> to,
  ) async {
    final boxes = await sealGroupControl(
      signed,
      to,
      me: myMemberIdHex,
      groupId: groupId,
    );
    boxesSealed += boxes.length;
    return boxes;
  }

  /// Boxes of what nobody here has asked for: a member whose key is unusable
  /// is left out instead of stopping the rest.
  Future<void> _queue(
    Uint8List signed,
    Iterable<GroupMemberInfo> to,
    String recordId,
    int epoch,
  ) async {
    for (final m in to) {
      try {
        final box = (await _sealFor(signed, [m]))[m.memberIdHex];
        if (box == null) continue;
        _outbox.put(
          GroupBox(
            recordId: recordId,
            recipient: _view.known(m),
            box: box,
            epoch: epoch,
          ),
        );
      } catch (_) {
        // Not a key at all.
      }
    }
  }

  // ------------------------------------------------------------- receive

  /// A sealed control out of the own group mailbox.
  Future<GroupReceipt> receive(List<int> payload, {required int nowMs}) =>
      _synchronized(() async {
        final admins = history.knownAdmins;
        final result = await _tryReceive(payload, nowMs);
        if (result == GroupReceipt.applied &&
            !admins.containsAll(history.knownAdmins)) {
          // It has brought who may have signed one of these.
          final early = List.of(_early);
          _early.clear();
          for (final held in early) {
            await _tryReceive(HEX.decode(held), nowMs);
          }
        }
        return result;
      });

  Future<GroupReceipt> _tryReceive(List<int> payload, int nowMs) async {
    try {
      return await _receive(payload, nowMs);
    } on AeadAuthenticationException {
      return GroupReceipt.dropped;
    } on FormatException {
      return GroupReceipt.dropped;
    }
  }

  Future<GroupReceipt> _receive(List<int> payload, int nowMs) async {
    final opened = await openGroupControl(
      payload,
      x25519Priv: _x25519Priv,
      groupId: groupId,
    );
    final rotation = opened.decoded.keyRotation;
    final notice = opened.decoded.removalNotice;
    if (rotation == null && notice == null) return GroupReceipt.dropped;
    if (rotation != null &&
        (rotation.members.length > maxGroupMembers ||
            _namesTwice(rotation.members) ||
            !rotation.members.every((m) => usableX25519Pub(m.x25519PubHex)) ||
            !rotation.members.any((m) => m.isAdmin))) {
      return GroupReceipt.dropped;
    }
    final signerId = await signerOf(opened, history);
    if (signerId == null) {
      // A notice carries no list: it may have overtaken the change that
      // brought its signer.
      if (notice != null) {
        _early.add(HEX.encode(payload));
        if (_early.length > maxEarly) _early.removeAt(0);
      }
      return GroupReceipt.dropped;
    }

    final GroupRecord record;
    if (rotation != null) {
      record = GroupRecord(
        id: GroupRecord.idOf(groupId, opened.control),
        parentId: rotation.parentId,
        signerIdHex: signerId,
        epoch: rotation.keyEpoch,
        members: rotation.members,
        name: rotation.groupName,
        receivedAtMs: nowMs,
      );
    } else if (notice!.parentId != null) {
      record = GroupRecord.removed(
        changeId: notice.changeId,
        signerIdHex: signerId,
        parentId: notice.parentId,
        epoch: notice.keyEpoch,
        receivedAtMs: nowMs,
      );
    } else {
      record = GroupRecord.lost(
        changeId: notice.changeId,
        signerIdHex: signerId,
        epoch: notice.keyEpoch,
        receivedAtMs: nowMs,
      );
    }
    if (history.record(record.id) != null || _dropped.containsKey(record.id)) {
      return GroupReceipt.known;
    }
    // Keys may be here without their record, if the stored ledger was not
    // readable: their counters go on.
    final held = session.holds(record.id);
    if (!history.add(record)) return GroupReceipt.dropped;
    if (rotation != null && !held) {
      final id = await session.addKeys(
        record.id,
        record.epoch,
        rotation.groupSecret,
        [for (final m in rotation.members) m.memberIdHex],
        waiting: !history.isValid(record.id),
      );
      if (id != record.id) {
        history.remove(record.id);
        return GroupReceipt.known;
      }
    }
    history.limitWaiting(maxWaiting);
    await _settle(nowMs);

    // Passed on at once, the plain bytes are not kept.
    if (rotation != null &&
        (record.parentId != null || record.adminIds.length > 1)) {
      await _passOn(opened.signed, record);
    }
    return GroupReceipt.applied;
  }

  /// To the others listed, if the change is valid or by an admin of the list
  /// in force, and only to who is in that list or the one before.
  Future<void> _passOn(Uint8List signed, GroupRecord record) async {
    if (history.record(record.id) == null) return;
    final path = [
      for (final r in history.path)
        if (!r.isNotice) r,
    ];
    final head = path.last;
    if (!history.isValid(record.id) &&
        !head.adminIds.contains(record.signerIdHex)) {
      return;
    }
    final around = path.reversed.take(2);
    await _queue(
      signed,
      record.members.where(
        (m) =>
            m.memberIdHex != record.signerIdHex &&
            around.any((r) => r.lists(m.memberIdHex)),
      ),
      record.id,
      record.epoch,
    );
    _capBoxes(record.signerIdHex!);
  }

  /// Keeps the newest of the boxes sent for changes of [signerIdHex].
  void _capBoxes(String signerIdHex) {
    String id(GroupBox b) => b.recordId.startsWith(GroupOutbox.lostPrefix)
        ? b.recordId.substring(GroupOutbox.lostPrefix.length)
        : b.recordId;
    final of = [
      for (final b in _outbox.all)
        if (!b.own && history.record(id(b))?.signerIdHex == signerIdHex) b,
    ];
    for (final b in of.take(max(0, of.length - maxBoxesPerSigner))) {
      _outbox.confirmed(b.recordId, b.memberIdHex);
    }
  }

  // -------------------------------------------------------------- settle

  /// What follows after records or time have moved on. To be called now and
  /// then, so that old records go.
  Future<void> settle({required int nowMs}) =>
      _synchronized(() => _settle(nowMs));

  Future<void> _settle(
    int nowMs, {
    (String, List<GroupMemberInfo>)? made,
  }) async {
    final before = {for (final r in history.path) r.id};
    final evicted = history.evicted;
    final removed = history.settle(intents, nowMs);
    while (true) {
      final twins = await session.setWaiting({
        for (final r in history.waiting) r.id,
      });
      if (twins.isEmpty) break;
      twins.forEach(history.remove);
      await session.dropKeys(twins);
      removed.addAll(history.settle(intents, nowMs));
    }
    // Never a notice: it has no keys.
    await session.switchTo(history.path.lastWhere((r) => !r.isNotice).id);
    // Superseded keys on the path stay as long as the session keeps them.
    await session.dropKeys(removed.where((id) => !before.contains(id)));
    // What a limit threw out may come again, unless a message went out under
    // it: its counters must not start anew.
    for (final id in removed) {
      if (!evicted.contains(id) || _used.contains(id)) _dropped[id] = nowMs;
    }
    _dropped.removeWhere((_, at) => at < nowMs - 2 * GroupHistory.maxAgeMs);
    while (_dropped.length > maxDropped) {
      _dropped.remove(_dropped.keys.first);
    }
    final gone = removed.toSet();
    _outbox.removeRecords(gone);
    _used.removeAll(gone);
    _told.removeWhere((t) => gone.contains(t.split(':').first));

    final head = history.head;
    if (head.id != _headId) {
      _headId = head.id;
      _leaveConfirmed = _leftDone = false;
      if (!head.isNotice) {
        // A mailbox update may have arrived while sealing an own change.
        _view.members = made != null && made.$1 == head.id
            ? [
                for (final m in made.$2)
                  m.memberIdHex == myMemberIdHex ? m : _view.forRotation(m),
              ]
            : [for (final m in head.members) _view.withKnownEndpoint(m)];
        if (head.name.isNotEmpty) _view.label = head.name;
      }
    }

    for (final (:member, :lost) in strays(history)) {
      if (!_told.add('${lost.id}:${member.memberIdHex}')) continue;
      final signed = await _sign(
        GroupControl.notice(
          RemovalNotice(keyEpoch: lost.epoch, changeId: lost.id),
        ).encode(),
      );
      // Beside the change itself, whose box may still have to go out.
      await _queue(
        signed,
        [member],
        '${GroupOutbox.lostPrefix}${lost.id}',
        lost.epoch,
      );
      _capBoxes(lost.signerIdHex!);
    }
  }

  // --------------------------------------------------------------- boxes

  /// What can go out now, each with the recipient's newest known mailbox.
  /// Own boxes wait until the state holding them is stored: its revision at
  /// [storedRevision], or without one its epoch at [storedEpoch]; with
  /// neither, the caller does not ask for that. While their change is not on
  /// the path they wait anyway, unless a message went out under it.
  List<GroupBox> sendable({int? storedEpoch, int? storedRevision}) {
    final onPath = {for (final r in history.path) r.id};
    bool stored(GroupBox b) {
      if (b.revision == 0) return true;
      if (storedRevision != null && storedRevision > 0) {
        return b.revision <= storedRevision;
      }
      return storedEpoch == null || b.epoch <= storedEpoch;
    }

    return [
      for (final b in _outbox.all)
        if (!b.own ||
            (onPath.contains(b.recordId)
                ? stored(b)
                : _used.contains(b.recordId)))
          GroupBox(
            recordId: b.recordId,
            recipient: _view.known(b.recipient),
            box: b.box,
            epoch: b.epoch,
            own: b.own,
            limited: b.limited,
            attempts: b.attempts,
            revision: b.revision,
          ),
    ];
  }

  /// The own boxes of the list in force, by member id.
  Map<String, Uint8List> get pendingRotations => {
    for (final b in _outbox.all)
      if (b.own && !b.limited) b.memberIdHex: b.box,
  };

  /// True if there was such a box.
  bool confirmed(String recordId, String memberIdHex) {
    _noteLeft(recordId, memberIdHex);
    return _outbox.confirmed(recordId, memberIdHex);
  }

  /// Another admin has the own leave.
  void _noteLeft(String recordId, String memberIdHex) {
    final head = history.head;
    if (recordId == head.id &&
        head.signerIdHex == myMemberIdHex &&
        !head.lists(myMemberIdHex) &&
        head.adminIds.contains(memberIdHex)) {
      _leaveConfirmed = true;
    }
  }

  /// One submission; [acked]: it asked for a confirmation. True if the box
  /// is given up.
  bool attempted(String recordId, String memberIdHex, {required bool acked}) {
    final givenUp = _outbox.attempted(recordId, memberIdHex, acked: acked);
    // There is no confirmation to wait for.
    if (givenUp && !acked) _noteLeft(recordId, memberIdHex);
    return givenUp;
  }

  // --------------------------------------------------------------- lines

  List<GroupChangeLine> changes() {
    final path = history.path;
    // The next list repeats the name a message has already told.
    final told = {for (final line in _renames) line.renamedTo};
    final own = _removalLine();
    return [
      for (final line in changeLines(path))
        (
          id: line.id,
          signerIdHex: line.signerIdHex,
          signerName: line.signerName,
          added: line.added,
          removed: line.removed,
          madeAdmin: line.madeAdmin,
          adminTaken: line.adminTaken,
          renamedTo: told.contains(line.renamedTo) ? null : line.renamedTo,
          left: line.left,
        ),
      ..._renames,
      ?own,
    ];
  }

  /// Of a removal which came as a notice; a list without the own entry has
  /// its line already.
  GroupChangeLine? _removalLine() {
    final head = history.head;
    if (!head.isNotice) return null;
    final me = _view.members
        .where((m) => m.memberIdHex == myMemberIdHex)
        .firstOrNull;
    if (me == null) return null;
    final signer = head.signerIdHex!;
    return (
      // The id the others have for the same change.
      id: head.lostId == null ? head.id.split(':')[1] : head.id,
      signerIdHex: signer,
      signerName: nameIn(history.path.reversed, signer),
      added: const [],
      removed: [me],
      madeAdmin: const [],
      adminTaken: const [],
      renamedTo: null,
      left: false,
    );
  }

  /// Changes held which are not in force: their lines are to be taken back.
  Set<String> lostIds() => {
    for (final r in history.losing)
      if (!r.isNotice) r.id,
  };

  // ------------------------------------------------------------ messages

  Future<Uint8List> encrypt(List<int> plaintext) => _synchronized(() {
    final id = session.recordId;
    if (id != null) _used.add(id);
    return session.encrypt(
      plaintext,
      myMemberIdHex: myMemberIdHex,
      mySignSeed: _signSeed,
    );
  });

  Future<GroupDecryptResult> decrypt(List<int> payload) => session.decrypt(
    payload,
    siblingPossible: _siblingPossible,
    held: (recordId, sender) =>
        // Without a second admin nothing can have competed.
        _siblingPossible &&
        history.cameLate(recordId, lateAfterMs) &&
        !_view.members.any((m) => m.memberIdHex == sender),
  );

  /// Notes whether the sender of [message] is [behind]. [sentAtMs] is the
  /// time the message names, by the sender's clock: what was sent before the
  /// change in force came says nothing, however late it arrives.
  void noteSender(
    GroupDecryptResult message, {
    required int sentAtMs,
    required int nowMs,
  }) {
    final sender = message.senderMemberIdHex;
    final since = min(sentAtMs, nowMs) - history.head.receivedAtMs;
    if (!severalAdmins || message.epoch >= epoch) {
      _behind.remove(sender);
    } else if (since > behindAfterMs) {
      _behind.add(sender);
    } else if (since > 0) {
      _behind.remove(sender);
    }
  }

  /// A mailbox update of the authenticated sender; true if it changed
  /// something.
  bool applyMailbox(GroupDecryptResult from, List<int> ohId, String endpoint) =>
      _view.applyMailbox(
        from.senderMemberIdHex,
        from.epoch,
        from.recordId,
        from.counter,
        ohId,
        endpoint,
      );

  void setOwnMailbox(List<int> ohId, String endpoint) =>
      _view.setOwnMailbox(ohId, endpoint);

  /// A rename sent as a message, which only a sole admin does. With the id of
  /// that message it gets a line.
  bool applyRename(String senderMemberIdHex, String name, {String? messageId}) {
    final admins = history.head.adminIds;
    if (admins.length != 1 || !admins.contains(senderMemberIdHex)) return false;
    if (messageId != null && name != _view.label) {
      _renames.removeWhere((l) => l.id == messageId);
      _renames.add((
        id: messageId,
        signerIdHex: senderMemberIdHex,
        signerName: nameIn([history.head], senderMemberIdHex),
        added: const [],
        removed: const [],
        madeAdmin: const [],
        adminTaken: const [],
        renamedTo: name,
        left: false,
      ));
      if (_renames.length > maxRenames) _renames.removeAt(0);
    }
    _view.label = name;
    return true;
  }

  Future<T> _synchronized<T>(Future<T> Function() action) {
    final result = _pending.then((_) => action());
    _pending = result.then((_) {}, onError: (_) {});
    return result;
  }
}
