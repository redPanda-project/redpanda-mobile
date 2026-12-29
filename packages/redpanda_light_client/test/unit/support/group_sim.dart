/// Devices of one group around real [GroupLedger]s and simulated mailboxes.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:hex/hex.dart';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/group_intents.dart';
import 'package:redpanda_light_client/src/crypto/group_ledger.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';

final simGroupId = 'ab' * 32;

/// The number of a message from somebody who was never a member.
const strangerMessage = -2;

const simBudgets = (plain: 100000, acked: 100000);

/// A control box or a group message in a mailbox.
typedef Mail = ({bool control, Uint8List bytes, int message});

class Device {
  final String name;
  final String id;
  final Uint8List seed;
  final Uint8List x25519Priv;
  final String x25519Pub;

  GroupLedger? ledger;
  GroupRegistration? registration;
  String? stored;
  int storedEpoch = 0;
  List<GroupMemberInfo> storedMembers = const [];
  String storedLabel = '';
  Map<String, List<int>> storedBoxes = const {};
  bool online = true;
  final List<Mail> mailbox = [];

  /// Taken from the mailbox since the last store: back after a crash.
  final List<Mail> unstored = [];
  final List<Mail> buffer = [];
  final Set<int> read = {};

  /// Intents asked for and given up, and both as last stored.
  int requested = 0;
  int closed = 0;
  int storedRequested = 0;
  int storedClosed = 0;

  /// Every record it has ever held.
  final Set<String> held = {};

  /// When each record it holds came, by the clock of the simulation.
  final Map<String, int> arrived = {};

  Device(this.name, this.id, this.seed, this.x25519Priv, this.x25519Pub);

  GroupMemberInfo info(int role) => GroupMemberInfo(
    memberIdHex: id,
    displayName: name,
    ohId: List.filled(20, name.codeUnitAt(0)),
    ohEndpoint: '127.0.0.1:4000',
    x25519PubHex: x25519Pub,
    role: role,
  );

  static Future<Device> create(String name) async {
    final sign = await crypto.signatures.signer.generateKeyPair();
    final dh = await crypto.e2e.dh.generateKeyPair();
    return Device(
      name,
      HEX.encode(sign.publicKey.bytes),
      Uint8List.fromList(sign.privateKey.bytes),
      Uint8List.fromList(dh.privateKey.bytes),
      HEX.encode(dh.publicKey.bytes),
    );
  }

  GroupLedger get group => ledger!;
}

class Sim {
  final List<Device> devices = [];
  int now = 1000000;
  int made = 0;

  /// Times a former admin has declared its leave lost.
  int cheats = 0;

  /// The lists a former admin has sent along with that, each with his leave.
  final Map<String, String> declared = {};

  /// Whether [d] has one of them in force. Who was removed, or left, before
  /// that admin did never hears of its leave and takes it for an admin still.
  bool fooled(Device d) => declared.containsKey(d.group.headId);

  /// A known limit: [d] has such a list in force and never got the record of
  /// that leave. It cannot tell the list from an admin's, and the later lists
  /// of the admins, built on what it does not know, no longer count for it.
  bool unaware(Device d) =>
      fooled(d) && !d.held.contains(declared[d.group.headId]);

  /// Changes made only to bring back a stranded device.
  int extraChanges = 0;

  /// Message number → who was listed by its sender when it was sent.
  final List<Set<String>> sent = [];
  final List<String> senders = [];

  /// Message number → the change under whose key it was sent.
  final List<String> under = [];

  /// `sender/record/counter` → message number.
  final Map<String, int> counters = {};
  final List<String> problems = [];

  /// Why a device threw a message away, by `device number`.
  final Map<String, String> dropped = {};

  Device device(String id) => devices.firstWhere((d) => d.id == id);

  /// A group as today's app has stored it: epoch 1, the first one admin.
  Future<void> existingGroup(List<String> names) async {
    for (final name in names) {
      devices.add(await Device.create(name));
    }
    final list = [for (final (i, d) in devices.indexed) d.info(i == 0 ? 0 : 1)];
    final secret = crypto.random.bytes(GroupCryptoSession.secretLength);
    for (final (i, d) in devices.indexed) {
      final session = GroupCryptoSession.empty(simGroupId);
      await session.installEpoch(1, secret, [
        for (final m in list) m.memberIdHex,
      ]);
      _register(d, list, 1, session.toJson(), i == 0);
    }
  }

  void _register(
    Device d,
    List<GroupMemberInfo> members,
    int epoch,
    String? state,
    bool admin,
  ) {
    d.registration = GroupRegistration(
      groupId: simGroupId,
      label: 'group',
      isAdmin: admin,
      myMemberIdHex: d.id,
      mySignSeed: d.seed,
      myX25519Priv: d.x25519Priv,
      keyEpoch: epoch,
      members: members,
      cryptoStateJson: state,
    );
    d.ledger = GroupLedger.open(d.registration!, nowMs: now);
    store(d);
  }

  String? plainMember;

  /// One more member of [existingGroup], a plain one.
  Future<void> addPlainMember(String name) async {
    final d = await Device.create(name);
    final old = devices.where((x) => x.ledger != null).toList();
    final list = [...old.first.registration!.members, d.info(1)];
    final secret = crypto.random.bytes(GroupCryptoSession.secretLength);
    for (final x in [...old, d]) {
      final session = GroupCryptoSession.empty(simGroupId);
      await session.installEpoch(1, secret, [
        for (final m in list) m.memberIdHex,
      ]);
      _register(x, list, 1, session.toJson(), x == old.first);
    }
    devices.add(d);
    plainMember = d.id;
  }

  /// A newcomer who has accepted the invitation of [admin].
  void invite(Device d, Device admin) {
    if (d.ledger != null) return;
    _register(d, [admin.info(0), d.info(1)], 0, null, false);
  }

  /// The parent of every change any device has held.
  final Map<String, String?> parents = {};

  void _note(Device d) {
    for (final r in d.group.history.records) {
      parents[r.id] = r.parentId;
      d.held.add(r.id);
      d.arrived.putIfAbsent(r.id, () => now);
    }
  }

  /// Whether [d] got the losing change [id] more than [graceMs] after the one
  /// in force in its place: next to it or to what it was built on, or else the
  /// head.
  bool late(Device d, String id, int graceMs) {
    final path = d.group.history.path;
    final came = d.arrived[id];
    if (came == null || path.any((r) => r.id == id)) return false;
    String? winner;
    final seen = <String>{};
    for (String? at = id; at != null && winner == null; at = parents[at]) {
      if (!seen.add(at)) break;
      final parent = parents[at];
      if (parent == null || d.group.history.record(at) == null) break;
      winner = path
          .skip(1)
          .where((r) => !r.isNotice && r.parentId == parent)
          .firstOrNull
          ?.id;
    }
    return came - d.arrived[winner ?? path.last.id]! > graceMs;
  }

  void store(Device d) {
    _note(d);
    d.stored = d.group.toJson();
    d.storedEpoch = d.group.epoch;
    d.storedMembers = d.group.members;
    d.storedLabel = d.group.label;
    d.storedBoxes = d.group.pendingRotations;
    d.storedRequested = d.requested;
    d.storedClosed = d.closed;
    // A state of one admin only no longer holds what was carried out.
    if (!d.stored!.contains('"ledger"')) {
      d.storedClosed += d.group.intents.doneRecords.length;
    }
    d.unstored.clear();
  }

  /// Back to what was stored.
  void restart(Device d) {
    final r = d.registration!;
    d.ledger = GroupLedger.open(
      GroupRegistration(
        groupId: r.groupId,
        label: d.storedLabel,
        isAdmin: r.isAdmin,
        myMemberIdHex: r.myMemberIdHex,
        mySignSeed: r.mySignSeed,
        myX25519Priv: r.myX25519Priv,
        keyEpoch: r.keyEpoch,
        members: d.storedMembers,
        cryptoStateJson: d.stored,
        pendingRotations: d.storedBoxes,
      ),
      nowMs: now,
    );
    final held = {for (final r in d.group.history.records) r.id};
    d.arrived.removeWhere((id, _) => !held.contains(id));
    d.requested = d.storedRequested;
    d.closed = d.storedClosed;
    d.mailbox.addAll(d.unstored);
    d.unstored.clear();
  }

  Future<void> deliver(Device d, int index, {bool keep = false}) async {
    final mail = d.mailbox[index];
    if (!keep) {
      d.mailbox.removeAt(index);
      d.unstored.add(mail);
    }
    if (mail.control) {
      await d.group.receive(mail.bytes, nowMs: now);
      _note(d);
      for (final held in List.of(d.buffer)) {
        d.buffer.remove(held);
        await _read(d, held);
      }
    } else {
      await _read(d, mail);
    }
  }

  Future<void> _read(Device d, Mail mail) async {
    try {
      final r = await d.group.decrypt(mail.bytes);
      final key = '${r.senderMemberIdHex}/${r.recordId}/${r.counter}';
      final other = counters.putIfAbsent(key, () => mail.message);
      if (other != mail.message) problems.add('counter used twice: $key');
      if (mail.message == strangerMessage) {
        problems.add('${d.name} shows a message of who was never a member');
      }
      d.read.add(mail.message);
    } on GroupUnknownEpochException {
      d.buffer.add(mail);
    } catch (e) {
      // A second delivery, or a message for others.
      dropped['${d.name} ${mail.message}'] = '$e';
    }
  }

  Future<void> fetch(Device d) async {
    while (d.mailbox.isNotEmpty) {
      await deliver(d, 0);
    }
  }

  Future<void> work(Device d) async {
    int held() =>
        d.group.intents.queued.length + d.group.intents.doneRecords.length;
    final before = held();
    final results = await d.group.workIntents(
      budgets: () => simBudgets,
      nowMs: now,
    );
    _note(d);
    made += results.where((r) => r.$2 == GroupIntentOutcome.made).length;
    d.closed += before - held();
  }

  void request(Device d, GroupIntent intent) {
    d.group.request(intent);
    d.requested++;
  }

  /// Every intent is given up, carried out by a change in force, or waits
  /// because there is nothing it could do.
  List<String> get unfinished => [
    for (final d in devices)
      if (d.ledger case final group?) ...[
        if (d.requested !=
            d.closed +
                group.intents.queued.length +
                group.intents.doneRecords.length)
          '${d.name} lost an intent',
        if (!group.intents.doneRecords.every(
          {for (final r in group.history.path) r.id}.contains,
        ))
          '${d.name} holds an intent of a lost change as done',
        if (!group.isOut &&
            group.intents.queued.any(
              (i) => applyIntent(group.history.head, i, d.id) != null,
            ))
          '${d.name} has an intent left to carry out',
      ],
  ];

  /// Fetch, then carry out [intent], as the app does it.
  Future<void> change(Device d, GroupIntent intent) async {
    request(d, intent);
    await fetch(d);
    await work(d);
    store(d);
  }

  /// Deposits what can go out; [confirm] says whether the confirmation of a
  /// box arrives.
  void flush(Device d, {bool Function()? confirm}) {
    for (final b in d.group.sendable(storedEpoch: d.storedEpoch)) {
      device(
        b.memberIdHex,
      ).mailbox.add((control: true, bytes: b.box, message: -1));
      if (confirm == null || confirm()) {
        d.group.confirmed(b.recordId, b.memberIdHex);
      } else {
        d.group.attempted(b.recordId, b.memberIdHex, acked: true);
      }
    }
  }

  /// Stored first, as the app does, then sent to everybody listed.
  Future<int?> send(Device d) async {
    if (d.ledger == null || d.group.isOut || !d.group.session.hasEpoch) {
      return null;
    }
    final number = sent.length;
    final Uint8List bytes;
    try {
      bytes = await d.group.encrypt(utf8.encode('$number'));
    } on StateError {
      return null;
    }
    store(d);
    sent.add({for (final m in d.group.members) m.memberIdHex});
    senders.add(d.id);
    under.add(d.group.session.recordId!);
    for (final m in d.group.members) {
      if (m.memberIdHex == d.id) continue;
      device(
        m.memberIdHex,
      ).mailbox.add((control: false, bytes: bytes, message: number));
    }
    return number;
  }

  bool get quiet => devices.every(
    (d) =>
        d.mailbox.isEmpty &&
        (d.ledger == null ||
            d.group.sendable(storedEpoch: d.storedEpoch).isEmpty &&
                d.group.intents.queued.isEmpty),
  );

  /// Everybody online until nothing is left to do.
  Future<bool> drain() async {
    for (var round = 0; round < 60; round++) {
      for (final d in devices) {
        d.online = true;
        if (d.ledger == null) continue;
        await fetch(d);
        await work(d);
        store(d);
        flush(d);
        store(d);
      }
      if (quiet) return true;
    }
    return false;
  }

  String view(Device d) {
    final g = d.group;
    final list = [
      for (final m in g.members) '${device(m.memberIdHex).name}${m.role}',
    ]..sort();
    return '${list.join(' ')} "${g.label}" e${g.epoch}';
  }

  /// Those who are in, by the views of the devices themselves.
  List<Device> get inside => [
    for (final d in devices)
      if (d.ledger != null && !d.group.isOut && d.group.session.hasEpoch) d,
  ];
}
