/// A member who was never an admin and sends what an honest app would not:
/// lists signed by itself, copies of secrets it was given, many of them, and
/// notices; also messages of a stranger under its own lists.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:hex/hex.dart';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_control.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/group_wire.dart';

import 'group_sim.dart';

/// An admin who has left and afterwards says that the leave lost, with a list
/// of its own to replace what was done since. Only once an admin who stayed
/// has acted on the leave: before that, who is not told could not follow.
Future<void> cheatingLeaver(Sim sim, Random random) async {
  final inside = sim.inside;
  for (final leaver in sim.devices) {
    final ledger = leaver.ledger;
    if (ledger == null || !ledger.isOut) continue;
    final leave = ledger.history.head;
    if (leave.isNotice || leave.signerIdHex != leaver.id) continue;
    final answered = inside.any((d) {
      final path = d.group.history.path;
      final at = path.indexWhere((r) => r.id == leave.id);
      if (at < 1) return false;
      var from = at;
      while (from > 1 && path[from - 1].signerIdHex == leaver.id) {
        from--;
      }
      // A newcomer's first list does not say who was there before.
      if (path[from - 1].epoch == 0) return false;
      final before = {for (final m in path[from - 1].members) m.memberIdHex};
      return path
          .skip(at + 1)
          .any(
            (r) => r.signerIdHex != leaver.id && before.contains(r.signerIdHex),
          );
    });
    if (!answered) continue;
    // Not who knows the group only from an invitation by the leaver: such a
    // device cannot tell who was there before the leaver's last changes.
    final told = [
      for (final d in inside)
        if (random.nextBool() && !_invitedBy(d, leaver)) d,
    ];
    if (told.isEmpty) continue;
    final list = GroupControl.rotation(
      KeyRotation(
        groupSecret: crypto.random.bytes(32),
        keyEpoch: leave.epoch + 1,
        members: [leaver.info(0), for (final d in told) d.info(1)],
        groupName: 'mine',
        parentId: HEX.encode(crypto.random.bytes(16)),
      ),
    );
    for (final to in told) {
      for (final control in [
        GroupControl.notice(
          RemovalNotice(keyEpoch: leave.epoch, changeId: leave.id),
        ),
        list,
      ]) {
        final signed = await signGroupControl(
          control.encode(),
          signSeed: leaver.seed,
          groupId: simGroupId,
        );
        final box = (await sealGroupControl(
          signed,
          [to.info(1)],
          me: leaver.id,
          groupId: simGroupId,
        ))[to.id]!;
        to.mailbox.add((control: true, bytes: box, message: -1));
      }
    }
    sim.cheats++;
    return;
  }
}

bool _invitedBy(Device d, Device admin) {
  final first = d.group.history.path.first;
  return first.epoch == 0 && first.lists(admin.id);
}

class Rogue {
  final Sim sim;
  final Device self;
  final Device stranger;
  final Random random;

  /// What it was sent: secret, epoch and parent.
  final List<(Uint8List, int, String?)> seen = [];

  Rogue._(this.sim, this.self, this.stranger, this.random);

  static Future<Rogue> create(Sim sim, Device self, Random random) async =>
      Rogue._(sim, self, await Device.create('S'), random);

  bool _chance(double p) => random.nextDouble() < p;
  T _pick<T>(List<T> from) => from[random.nextInt(from.length)];
  String _id() => HEX.encode(crypto.random.bytes(16));

  Future<void> _read() async {
    for (final mail in self.mailbox.where((m) => m.control)) {
      try {
        final rotation = (await openGroupControl(
          mail.bytes,
          x25519Priv: self.x25519Priv,
          groupId: simGroupId,
        )).decoded.keyRotation;
        if (rotation == null) continue;
        seen.add((rotation.groupSecret, rotation.keyEpoch, rotation.parentId));
      } on Exception {
        // Not for it.
      }
    }
  }

  Future<void> _send(Device to, GroupControl control) async {
    final signed = await signGroupControl(
      control.encode(),
      signSeed: self.seed,
      groupId: simGroupId,
    );
    final box = (await sealGroupControl(
      signed,
      [to.info(1)],
      me: self.id,
      groupId: simGroupId,
    ))[to.id]!;
    to.mailbox.add((control: true, bytes: box, message: -1));
  }

  Future<void> act() async {
    await _read();
    final targets = [
      for (final d in sim.devices)
        if (d != self && d.ledger != null) d,
    ];
    final to = _pick(targets);
    final head = to.group.headId;
    if (_chance(0.1)) {
      await _send(
        to,
        GroupControl.notice(
          RemovalNotice(
            keyEpoch: to.group.epoch + 1,
            changeId: _chance(0.5) && !head.contains(':') ? head : _id(),
            parentId: _chance(0.5) && !head.contains(':') ? head : null,
          ),
        ),
      );
      return;
    }
    final copy = seen.isNotEmpty && _chance(0.5) ? _pick(seen) : null;
    for (var left = _chance(0.1) ? 40 : 1; left > 0; left--) {
      final secret = copy?.$1 ?? crypto.random.bytes(32);
      final epoch = copy?.$2 ?? to.group.epoch + random.nextInt(3);
      await _send(
        to,
        GroupControl.rotation(
          KeyRotation(
            groupSecret: secret,
            keyEpoch: epoch,
            members: [
              self.info(_chance(0.5) ? 0 : 2),
              to.info(_chance(0.5) ? 1 : 2),
              stranger.info(1),
            ],
            groupName: 'mine',
            parentId: switch (random.nextInt(4)) {
              0 => null,
              1 => _id(),
              2 => copy?.$3,
              _ => head.contains(':') ? null : head,
            },
          ),
        ),
      );
      if (copy == null && _chance(0.3)) {
        final session = GroupCryptoSession.empty(simGroupId);
        if (epoch == 0) continue;
        await session.installEpoch(epoch, secret, [stranger.id]);
        to.mailbox.add((
          control: false,
          bytes: await session.encrypt(
            utf8.encode('hello'),
            myMemberIdHex: stranger.id,
            mySignSeed: stranger.seed,
          ),
          message: strangerMessage,
        ));
      }
    }
  }
}
