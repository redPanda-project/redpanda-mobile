import 'dart:typed_data';
import 'package:redpanda_light_client/src/domain/crypto_state_update.dart';
import 'package:redpanda_light_client/src/client/isolate_protocol.dart';
import 'package:redpanda_light_client/src/client/worker_replay_state.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/garlic_session_update.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/oh_fetch_status.dart';
import 'package:redpanda_light_client/src/domain/oh_mailbox_update.dart';
import 'package:redpanda_light_client/src/domain/rendezvous_state_update.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/counterpart_oh_update.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/garlic/node_scorer.dart';
import 'package:test/test.dart';

/// T110: the worker-restore projection used to live inside
/// `RedPandaIsolateClient._patchChannelReplay` and was untestable without an
/// isolate. These tests pin the behaviour a respawned worker depends on: it
/// must be restored with the LATEST crypto and mailbox state, never a stale
/// snapshot.
void main() {
  List<int> ohId(int b) => List<int>.filled(20, b);

  CmdAddChannelKeys channelCmd(String id) => CmdAddChannelKeys(
    id,
    List<int>.filled(32, 1),
    channelSecret: List<int>.filled(32, 2),
    ownDisplayName: 'me',
    counterpartOhId: ohId(9),
    counterpartOhEndpoint: 'old-host:59558',
    isChannelCreator: true,
    ratchetState: 'ratchet-v1',
    sessionTags: const {'aa': 1},
    pendingRgbHex: 'beef',
  );

  Future<OHRegistration> registration(
    int b, {
    String? channelId,
    String endpoint = 'host:59558',
    int cursor = 0,
  }) async => OHRegistration(
    ohId: ohId(b),
    keypair: await OHKeypair.generate(),
    expiresAtMs: 5000,
    channelId: channelId,
    serverEndpoint: endpoint,
    lastCursor: cursor,
  );

  CmdAddChannelKeys onlyChannel(WorkerReplayState replay) =>
      replay.replayCommands().whereType<CmdAddChannelKeys>().single;

  List<CmdRestoreOutboundHandle> handles(WorkerReplayState replay) => replay
      .replayCommands()
      .whereType<CmdRestoreOutboundHandle>()
      .toList(growable: false);

  test('a ratchet update replaces only the ratchet state', () {
    final replay = WorkerReplayState()..recordChannelKeys(channelCmd('c1'));
    replay.apply(
      const RatchetStateUpdate(channelId: 'c1', stateJson: 'ratchet-v2'),
    );

    final cmd = onlyChannel(replay);
    expect(cmd.ratchetState, equals('ratchet-v2'));
    expect(cmd.sessionTags, equals({'aa': 1}));
    expect(cmd.pendingRgbHex, equals('beef'));
    expect(cmd.counterpartOhEndpoint, equals('old-host:59558'));
    expect(cmd.isChannelCreator, isTrue);
    expect(cmd.ownDisplayName, equals('me'));
  });

  test('a garlic update is an authoritative snapshot (RGB may null)', () {
    final replay = WorkerReplayState()..recordChannelKeys(channelCmd('c1'));
    replay.apply(
      const GarlicSessionUpdate(channelId: 'c1', sessionTags: {'bb': 2}),
    );

    final cmd = onlyChannel(replay);
    expect(cmd.sessionTags, equals({'bb': 2}));
    expect(cmd.pendingRgbHex, isNull);
    // Untouched by a garlic update.
    expect(cmd.ratchetState, equals('ratchet-v1'));
  });

  test('a peer-OH update moves the primary and the whole set', () {
    final replay = WorkerReplayState()..recordChannelKeys(channelCmd('c1'));
    replay.apply(
      CounterpartOhUpdate(
        channelId: 'c1',
        descriptors: [
          OHDescriptor(
            serverEndpoint: 'new-host:59558',
            handleId: ohId(7),
            authPublicKey: List<int>.filled(32, 3),
          ),
          OHDescriptor(
            serverEndpoint: 'other-host:59558',
            handleId: ohId(8),
            authPublicKey: List<int>.filled(32, 4),
          ),
        ],
      ),
    );

    final cmd = onlyChannel(replay);
    expect(cmd.counterpartOhEndpoint, equals('new-host:59558'));
    expect(cmd.counterpartOhId, equals(ohId(7)));
    expect(cmd.counterpartOhSet, hasLength(2));
    expect(cmd.counterpartOhSet!.first.endpoint, equals('new-host:59558'));
    // Crypto state survives a mailbox move.
    expect(cmd.ratchetState, equals('ratchet-v1'));
  });

  test('an empty peer-OH set never clears the known mailbox', () {
    final replay = WorkerReplayState()..recordChannelKeys(channelCmd('c1'));
    replay.apply(const CounterpartOhUpdate(channelId: 'c1', descriptors: []));

    expect(onlyChannel(replay).counterpartOhEndpoint, equals('old-host:59558'));
  });

  test('state for an unknown channel does not resurrect it', () {
    final replay = WorkerReplayState();
    replay.apply(const RatchetStateUpdate(channelId: 'ghost', stateJson: 'x'));

    expect(replay.replayCommands(), isEmpty);
  });

  test('a mailbox update advances cursor and expiry of the handle', () async {
    final replay = WorkerReplayState();
    final oh = await registration(1, channelId: 'c1');
    replay.recordOutboundHandle(
      CmdRestoreOutboundHandle(
        ohId: oh.ohId,
        privateKeyBytes: oh.keypair.privateKeyBytes.toList(),
        expiresAtMs: oh.expiresAtMs,
        channelId: 'c1',
        serverEndpoint: 'host:59558',
      ),
    );

    replay.apply(
      OhMailboxUpdate(
        ohId: ohId(1),
        channelId: 'c1',
        lastCursor: 42,
        expiresAtMs: 9000,
      ),
    );

    final restored = handles(replay).single;
    expect(restored.lastCursor, equals(42));
    expect(restored.expiresAtMs, equals(9000));
    expect(restored.serverEndpoint, equals('host:59558'));
    expect(
      restored.privateKeyBytes,
      equals(oh.keypair.privateKeyBytes.toList()),
    );
  });

  test('a mailbox update for an unknown handle is ignored', () {
    final replay = WorkerReplayState();
    replay.apply(OhMailboxUpdate(ohId: ohId(5), lastCursor: 1, expiresAtMs: 1));
    expect(replay.replayCommands(), isEmpty);
  });

  test('an own-OH set replaces exactly that channel\'s handles', () async {
    final replay = WorkerReplayState();
    final dead = await registration(1, channelId: 'c1');
    final foreign = await registration(3, channelId: 'c2');
    for (final oh in [dead, foreign]) {
      replay.recordOutboundHandle(
        CmdRestoreOutboundHandle(
          ohId: oh.ohId,
          privateKeyBytes: oh.keypair.privateKeyBytes.toList(),
          expiresAtMs: oh.expiresAtMs,
          channelId: oh.channelId,
          serverEndpoint: oh.serverEndpoint,
        ),
      );
    }

    final fresh = await registration(2, channelId: 'c1', cursor: 5);
    replay.apply(OwnOhSetUpdate(channelId: 'c1', handles: [fresh]));

    final ids = handles(replay).map((c) => c.ohId.first).toSet();
    // The dead mailbox of c1 is gone, c2's handle untouched.
    expect(ids, equals({2, 3}));
    final restored = handles(replay).firstWhere((c) => c.channelId == 'c1');
    expect(restored.lastCursor, equals(5));
    expect(
      restored.privateKeyBytes,
      equals(fresh.keypair.privateKeyBytes.toList()),
    );
  });

  test('an empty own-OH set clears that channel only', () async {
    // The cache mirrors the worker's live set — it is not a "last known
    // good" store, so an emptied channel must not replay dead handles.
    final replay = WorkerReplayState();
    final mine = await registration(1, channelId: 'c1');
    final foreign = await registration(3, channelId: 'c2');
    for (final oh in [mine, foreign]) {
      replay.recordOutboundHandle(
        CmdRestoreOutboundHandle(
          ohId: oh.ohId,
          privateKeyBytes: oh.keypair.privateKeyBytes.toList(),
          expiresAtMs: oh.expiresAtMs,
          channelId: oh.channelId,
          serverEndpoint: oh.serverEndpoint,
        ),
      );
    }

    replay.apply(const OwnOhSetUpdate(channelId: 'c1', handles: []));

    expect(handles(replay).map((c) => c.ohId.first).toSet(), equals({3}));
  });

  test('a mailbox the worker gave up is not replayed', () async {
    final replay = WorkerReplayState();
    for (final oh in [
      await registration(1, channelId: 'c1'),
      await registration(2, channelId: 'c1'),
    ]) {
      replay.recordOutboundHandle(
        CmdRestoreOutboundHandle(
          ohId: oh.ohId,
          privateKeyBytes: oh.keypair.privateKeyBytes.toList(),
          expiresAtMs: oh.expiresAtMs,
          channelId: oh.channelId,
          serverEndpoint: oh.serverEndpoint,
        ),
      );
    }

    final gone = await registration(1, channelId: 'c1');
    replay.apply(OwnOhRemovedUpdate(ohId: gone.ohId, channelId: 'c1'));

    expect(handles(replay).map((c) => c.ohId.first).toSet(), equals({2}));
  });

  test('node scores are replayed, informational updates are not', () {
    final replay = WorkerReplayState();
    replay.apply(
      const NodeScoreUpdate([
        NodeScore(
          nodeIdHex: 'aa',
          successCount: 1,
          failureCount: 0,
          avgLatencyMs: 10,
          lastUpdatedMs: 1,
        ),
      ]),
    );
    replay.apply(const OhFetchStatus(ohId: [], success: true, atMs: 1));
    replay.apply(
      const GroupHandshakeEvent(
        channelId: 'c1',
        isProposal: true,
        groupIdHex: 'ff',
      ),
    );

    final commands = replay.replayCommands();
    expect(commands, hasLength(1));
    expect(
      (commands.single as CmdRestoreNodeScores).scores.single.nodeIdHex,
      equals('aa'),
    );
  });

  test('replay order is peers, channels, handles, groups, scores', () async {
    final replay = WorkerReplayState()
      ..recordPeer('1.2.3.4:59558')
      ..recordChannelKeys(channelCmd('c1'))
      ..recordGroup(
        CmdRegisterGroup(
          const GroupRegistration(
            groupId: 'g1',
            label: 'group',
            isAdmin: true,
            myMemberIdHex: 'aa',
            mySignSeed: [],
            myX25519Priv: [],
            keyEpoch: 1,
            members: [],
          ),
        ),
      )
      ..recordNodeScores(const [
        NodeScore(
          nodeIdHex: 'bb',
          successCount: 0,
          failureCount: 0,
          avgLatencyMs: 0,
          lastUpdatedMs: 0,
        ),
      ]);
    final oh = await registration(1, channelId: 'c1');
    replay.recordOutboundHandle(
      CmdRestoreOutboundHandle(
        ohId: oh.ohId,
        privateKeyBytes: oh.keypair.privateKeyBytes.toList(),
        expiresAtMs: oh.expiresAtMs,
        channelId: 'c1',
      ),
    );

    expect(
      replay.replayCommands().map((c) => c.runtimeType).toList(),
      equals([
        CmdAddPeer,
        CmdAddChannelKeys,
        CmdRestoreOutboundHandle,
        CmdRegisterGroup,
        CmdRestoreNodeScores,
      ]),
    );
  });

  test('an empty node-score snapshot sends no restore command', () {
    final replay = WorkerReplayState()..recordNodeScores(const []);
    expect(replay.replayCommands(), isEmpty);
  });

  group('T111: a partial re-register never costs the projection state', () {
    test('session tags, RGB and display name survive a subset re-register', () {
      final replay = WorkerReplayState()..recordChannelKeys(channelCmd('c1'));
      // Live state advanced past what any persisted row knows.
      replay.apply(
        const GarlicSessionUpdate(
          channelId: 'c1',
          sessionTags: {'live': 9},
          pendingRgbHex: 'cafe',
        ),
      );
      replay.apply(
        const RatchetStateUpdate(channelId: 'c1', stateJson: 'ratchet-v7'),
      );

      // Exactly the call `chat_screen.build` used to make: the channel row,
      // and nothing of the garlic session or the display name.
      replay.recordChannelKeys(
        CmdAddChannelKeys(
          'c1',
          List<int>.filled(32, 1),
          channelSecret: List<int>.filled(32, 2),
          counterpartOhId: ohId(9),
          counterpartOhEndpoint: 'old-host:59558',
          isChannelCreator: true,
          ratchetState: 'ratchet-v1',
        ),
      );

      final cmd = onlyChannel(replay);
      expect(cmd.sessionTags, equals({'live': 9}));
      expect(cmd.pendingRgbHex, equals('cafe'));
      expect(cmd.ownDisplayName, equals('me'));
      expect(cmd.ratchetState, equals('ratchet-v7'));
    });

    test('a re-register with a NEW display name updates the projection', () {
      // The one field a re-registration is allowed to CHANGE: the user
      // renamed themselves. The worker applies it (`RendezvousManager
      // .register`), so the projection must too — otherwise a respawn
      // replays the old name and the rename disappears from the DHT record.
      final replay = WorkerReplayState()..recordChannelKeys(channelCmd('c1'));
      replay.recordChannelKeys(
        CmdAddChannelKeys(
          'c1',
          List<int>.filled(32, 1),
          ownDisplayName: 'renamed',
          isChannelCreator: true,
        ),
      );
      expect(onlyChannel(replay).ownDisplayName, equals('renamed'));
    });

    test('a stale re-register never moves the counterpart mailbox back', () {
      final replay = WorkerReplayState()..recordChannelKeys(channelCmd('c1'));
      replay.apply(
        CounterpartOhUpdate(
          channelId: 'c1',
          descriptors: [
            OHDescriptor(
              serverEndpoint: 'new-host:59558',
              handleId: ohId(7),
              authPublicKey: List<int>.filled(32, 3),
            ),
          ],
        ),
      );

      replay.recordChannelKeys(channelCmd('c1')); // carries ohId(9) again

      final cmd = onlyChannel(replay);
      expect(cmd.counterpartOhId, equals(ohId(7)));
      expect(cmd.counterpartOhEndpoint, equals('new-host:59558'));
      expect(cmd.counterpartOhSet, hasLength(1));
    });

    test('a consumed RGB is not resurrected by a re-register', () {
      final replay = WorkerReplayState()..recordChannelKeys(channelCmd('c1'));
      // The block was used; the live snapshot has no pending RGB any more.
      replay.apply(
        const GarlicSessionUpdate(channelId: 'c1', sessionTags: {'aa': 1}),
      );

      replay.recordChannelKeys(channelCmd('c1')); // still carries 'beef'

      expect(onlyChannel(replay).pendingRgbHex, isNull);
    });

    test('a re-register still fills gaps the projection has', () {
      // A channel first registered before anything was known about the
      // partner's mailbox or the ratchet.
      final replay = WorkerReplayState()
        ..recordChannelKeys(
          CmdAddChannelKeys(
            'c1',
            List<int>.filled(32, 1),
            isChannelCreator: false,
          ),
        );

      replay.recordChannelKeys(channelCmd('c1'));

      final cmd = onlyChannel(replay);
      expect(cmd.channelSecret, equals(List<int>.filled(32, 2)));
      expect(cmd.ownDisplayName, equals('me'));
      expect(cmd.counterpartOhId, equals(ohId(9)));
      expect(cmd.ratchetState, equals('ratchet-v1'));
      expect(cmd.sessionTags, equals({'aa': 1}));
      // The role is the channel's identity, not something a later caller
      // gets to flip.
      expect(cmd.isChannelCreator, isFalse);
    });
  });

  group('TD117: rendezvous merge state', () {
    test('is replayed after the channel it belongs to', () {
      final replay = WorkerReplayState()
        ..recordChannelKeys(channelCmd('c1'))
        ..apply(
          const RendezvousStateUpdate(
            channelId: 'c1',
            mergeStateJson: '[{"pid":"aa"}]',
          ),
        );

      final cmds = replay.replayCommands();
      final restore = cmds.whereType<CmdRestoreRendezvousState>().single;
      expect(restore.channelId, 'c1');
      expect(restore.mergeStateJson, '[{"pid":"aa"}]');
      // The worker registers a channel's rendezvous state in addChannelKeys,
      // so entries restored before that would have nowhere to go.
      expect(
        cmds.indexOf(restore),
        greaterThan(cmds.indexWhere((c) => c is CmdAddChannelKeys)),
      );
    });

    test('keeps the newest snapshot per channel', () {
      final replay = WorkerReplayState()
        ..recordChannelKeys(channelCmd('c1'))
        ..recordChannelKeys(channelCmd('c2'))
        ..apply(
          const RendezvousStateUpdate(channelId: 'c1', mergeStateJson: 'old'),
        )
        ..apply(
          const RendezvousStateUpdate(channelId: 'c1', mergeStateJson: 'new'),
        )
        ..apply(
          const RendezvousStateUpdate(channelId: 'c2', mergeStateJson: 'c2'),
        );

      final restores = replay
          .replayCommands()
          .whereType<CmdRestoreRendezvousState>()
          .toList();
      expect(
        {for (final r in restores) r.channelId: r.mergeStateJson},
        {'c1': 'new', 'c2': 'c2'},
      );
    });

    test('a channel without rendezvous state replays no restore', () {
      final replay = WorkerReplayState()..recordChannelKeys(channelCmd('c1'));
      expect(
        replay.replayCommands().whereType<CmdRestoreRendezvousState>(),
        isEmpty,
      );
    });
  });

  test('a group update moves the replayed registration along (T234)', () {
    const before = GroupMemberInfo(
      memberIdHex: 'bb',
      displayName: 'Bob',
      ohId: [1],
      x25519PubHex: '',
      role: 1,
    );
    const after = GroupMemberInfo(
      memberIdHex: 'bb',
      displayName: 'Bob',
      ohId: [2],
      x25519PubHex: '',
      role: 1,
    );
    final replay = WorkerReplayState()
      ..recordGroup(
        CmdRegisterGroup(
          const GroupRegistration(
            groupId: 'g',
            label: 'old',
            isAdmin: true,
            myMemberIdHex: 'aa',
            mySignSeed: [3],
            myX25519Priv: [4],
            keyEpoch: 1,
            members: [before],
          ),
        ),
      )
      ..apply(
        const GroupStateUpdate(
          groupId: 'g',
          label: 'new',
          keyEpoch: 2,
          members: [after],
          cryptoStateJson: '{}',
          pendingItems: [],
          pendingRotations: {},
        ),
      );

    final group = replay
        .replayCommands()
        .whereType<CmdRegisterGroup>()
        .single
        .registration;
    expect(group.members, [after]);
    expect(group.keyEpoch, 2);
    expect(group.cryptoStateJson, '{}');
    expect(group.isAdmin, isTrue);
    expect(group.mySignSeed, [3]);
  });

  test('an update of the membership a new join replaced is not replayed', () {
    GroupRegistration join(String memberId) => GroupRegistration(
      groupId: 'g',
      label: 'new',
      isAdmin: false,
      myMemberIdHex: memberId,
      mySignSeed: const [3],
      myX25519Priv: const [4],
      keyEpoch: 0,
      members: const [],
    );
    final replay = WorkerReplayState()
      ..recordGroup(CmdRegisterGroup(join('bb')))
      ..apply(
        const GroupStateUpdate(
          groupId: 'g',
          myMemberIdHex: 'aa',
          label: 'old',
          keyEpoch: 9,
          members: [],
          cryptoStateJson: '{}',
          pendingItems: [],
          pendingRotations: {},
        ),
      );

    final group = replay
        .replayCommands()
        .whereType<CmdRegisterGroup>()
        .single
        .registration;
    expect(group.label, 'new');
    expect(group.keyEpoch, 0);
    expect(group.cryptoStateJson, isNull);
  });

  test('a forgotten group and its mailboxes are not replayed, also after a '
      'late update', () async {
    final oh = await registration(1, channelId: 'g');
    final other = await registration(2, channelId: 'c1');
    CmdRestoreOutboundHandle restore(OHRegistration r) =>
        CmdRestoreOutboundHandle(
          ohId: r.ohId,
          privateKeyBytes: r.keypair.privateKeyBytes.toList(),
          expiresAtMs: r.expiresAtMs,
          channelId: r.channelId,
          serverEndpoint: r.serverEndpoint,
        );
    final join = CmdRegisterGroup(
      const GroupRegistration(
        groupId: 'g',
        label: 'group',
        isAdmin: false,
        myMemberIdHex: 'aa',
        mySignSeed: [],
        myX25519Priv: [],
        keyEpoch: 1,
        members: [],
      ),
    );
    final replay = WorkerReplayState()
      ..recordGroup(join)
      ..recordOutboundHandle(restore(oh))
      ..recordOutboundHandle(restore(other));

    expect(replay.forgetGroup('g'), isTrue);
    replay
      ..apply(OwnOhSetUpdate(channelId: 'g', handles: [oh]))
      ..apply(
        const GroupStateUpdate(
          groupId: 'g',
          label: 'late',
          keyEpoch: 2,
          members: [],
          cryptoStateJson: '{}',
          pendingItems: [],
          pendingRotations: {},
        ),
      );

    expect(replay.replayCommands().whereType<CmdRegisterGroup>(), isEmpty);
    expect(handles(replay).map((cmd) => cmd.channelId), ['c1']);

    // Joined again: its mailbox sets count again.
    replay
      ..recordGroup(join)
      ..apply(OwnOhSetUpdate(channelId: 'g', handles: [oh]));
    expect(handles(replay).map((cmd) => cmd.channelId), ['c1', 'g']);
  });

  test('mailboxes without a group are forgotten, those of a channel are '
      'not', () async {
    final oh = await registration(1, channelId: 'g');
    final other = await registration(2, channelId: 'c1');
    CmdRestoreOutboundHandle restore(OHRegistration r) =>
        CmdRestoreOutboundHandle(
          ohId: r.ohId,
          privateKeyBytes: r.keypair.privateKeyBytes.toList(),
          expiresAtMs: r.expiresAtMs,
          channelId: r.channelId,
          serverEndpoint: r.serverEndpoint,
        );
    final replay = WorkerReplayState()
      ..recordChannelKeys(
        CmdAddChannelKeys('c1', List.filled(32, 1), isChannelCreator: true),
      )
      ..recordOutboundHandle(restore(oh))
      ..recordOutboundHandle(restore(other));

    replay.recordGroup(
      CmdRegisterGroup(
        const GroupRegistration(
          groupId: 'c1',
          label: 'group',
          isAdmin: false,
          myMemberIdHex: 'aa',
          mySignSeed: [],
          myX25519Priv: [],
          keyEpoch: 0,
          members: [],
        ),
      ),
    );

    expect(replay.forgetGroup('c1'), isFalse);
    expect(replay.forgetGroup('g'), isTrue);

    expect(replay.replayCommands().whereType<CmdRegisterGroup>(), isEmpty);
    expect(handles(replay).map((cmd) => cmd.channelId), ['c1']);
  });

  test('a group without a key is replaced by a join with another identity '
      'and kept otherwise', () {
    CmdRegisterGroup join(String memberId, {int keyEpoch = 0}) =>
        CmdRegisterGroup(
          GroupRegistration(
            groupId: 'g',
            label: 'group',
            isAdmin: false,
            myMemberIdHex: memberId,
            mySignSeed: const [],
            myX25519Priv: const [],
            keyEpoch: keyEpoch,
            members: const [],
          ),
        );
    String replayed(WorkerReplayState state) => state
        .replayCommands()
        .whereType<CmdRegisterGroup>()
        .single
        .registration
        .myMemberIdHex;

    final unkeyed = WorkerReplayState()
      ..recordGroup(join('aa'))
      ..recordGroup(join('bb'));
    expect(replayed(unkeyed), 'bb');

    final keyed = WorkerReplayState()
      ..recordGroup(join('aa', keyEpoch: 1))
      ..recordGroup(join('bb'));
    expect(replayed(keyed), 'aa');

    // The same identity again keeps what has been learned since.
    final patched = WorkerReplayState()
      ..recordGroup(join('aa'))
      ..apply(
        const GroupStateUpdate(
          groupId: 'g',
          label: 'renamed',
          keyEpoch: 0,
          members: [],
          cryptoStateJson: '{}',
          pendingItems: [],
          pendingRotations: {},
        ),
      )
      ..recordGroup(join('aa'));
    expect(
      patched
          .replayCommands()
          .whereType<CmdRegisterGroup>()
          .single
          .registration
          .label,
      'renamed',
    );
  });

  test('the crypto state is replayed with confirmed writes and changes', () {
    StoredBundle bundle(int id, {int seq = 1}) => StoredBundle(
      fingerprint: Uint8List(32)..[0] = id,
      seq: seq,
      bundleHash: Uint8List(32),
      keepUntil: 10,
    );
    final replay = WorkerReplayState()
      ..recordCryptoState(
        StoredCryptoState(
          policyUnreadable: true,
          bundles: [bundle(1), bundle(2), bundle(3)],
        ),
      );
    // asking for a write changes nothing
    replay.apply(PolicyStoreRequest(signedPolicy: Uint8List.fromList([1])));
    StoredCryptoState replayed() =>
        (replay.replayCommands().first as CmdRestoreCryptoState).state;
    expect(replayed().signedPolicy, isNull);
    expect(replayed().policyUnreadable, isTrue);

    replay
      ..recordStoredPolicy(Uint8List.fromList([2]))
      ..apply(
        BundleCacheUpdate(
          upserts: [bundle(1, seq: 2)],
          removed: [bundle(2).fingerprint],
        ),
      );
    expect(replayed().signedPolicy, [2]);
    expect(replayed().policyUnreadable, isFalse);
    expect(
      [for (final b in replayed().bundles) (b.fingerprint[0], b.seq)],
      [(3, 1), (1, 2)],
    );
  });

  test('a second handover of the crypto state adds to the first', () {
    StoredBundle bundle(int id, {int seq = 1}) => StoredBundle(
      fingerprint: Uint8List(32)..[0] = id,
      seq: seq,
      bundleHash: Uint8List(32),
      keepUntil: 10,
    );
    final replay = WorkerReplayState()
      ..recordCryptoState(const StoredCryptoState(policyUnreadable: true))
      ..apply(
        BundleCacheUpdate(upserts: [bundle(1, seq: 3), bundle(2, seq: 3)]),
      )
      ..recordCryptoState(
        StoredCryptoState(
          signedPolicy: Uint8List.fromList([2]),
          bundles: [bundle(2, seq: 9), bundle(1), bundle(4)],
        ),
      )
      ..recordCryptoState(const StoredCryptoState(policyUnreadable: true));

    final state =
        (replay.replayCommands().first as CmdRestoreCryptoState).state;
    expect(state.signedPolicy, [2]);
    expect(state.policyUnreadable, isFalse);
    expect(
      {for (final b in state.bundles) b.fingerprint[0]: b.seq},
      {1: 3, 2: 9, 4: 1},
    );
  });
}
