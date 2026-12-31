import 'dart:async';
import 'dart:typed_data';

import 'package:redpanda_light_client/redpanda_light_client.dart';

/// Test double for [RedPandaClient] with scriptable send behaviour and
/// manually controllable incoming/update streams.
class FakeRedPandaClient implements RedPandaClient {
  @override
  Future<String> sendSign(
    String conversationId,
    Sign sign, {
    required bool otherMailbox,
    DateTime? deadline,
  }) async => '00' * 16;

  @override
  Future<void> sendPicturePiece(
    String conversationId,
    Uint8List bytes, {
    required int turn,
  }) async {}

  @override
  Future<void> sendPictureReport(
    String conversationId,
    PictureReport report, {
    required int turn,
    DateTime? deadline,
  }) async {}

  late final incomingController = StreamController<DecryptedMessage>.broadcast(
    sync: true,
  )..stream.listen((message) => stateController.add(message));

  /// The batches answered, as (id, stored, left out).
  final confirmed = <(String, bool, Set<String>)>[];

  @override
  void confirmReceived(
    String batchId, {
    bool stored = true,
    Set<String> notStored = const {},
  }) => confirmed.add((batchId, stored, notStored));

  /// The one state channel (T110) — tests push any [StateUpdate] into it.
  final stateController = StreamController<StateUpdate>.broadcast();

  /// When set, [sendMessage] throws this error instead of succeeding.
  Object? sendError;

  /// Awaited at the start of every [sendMessage] — lets a
  /// test hold a send open (T112: prove that a message enqueued during a
  /// running pass still goes out) or interleave an ACK with an in-flight
  /// send.
  Future<void> Function()? beforeSend;

  final List<({String channelId, String content, String? messageId})>
  sentMessages = [];
  final List<MessageBody> sentBodies = [];
  final List<OHRegistration> restoredHandles = [];
  final Map<String, List<int>> channelKeys = {};
  final Map<String, bool> channelCreatorRoles = {};
  final Map<String, String> restoredRatchetStates = {};
  final Map<String, Map<String, int>> restoredSessionTags = {};
  final Map<String, String> restoredPendingRgbs = {};
  final List<NodeScore> restoredNodeScores = [];

  @override
  bool keepsCryptoState = false;
  final List<StoredCryptoState> restoredCryptoStates = [];
  final List<({Uint8List signedPolicy, bool stored})> policyConfirmations = [];

  @override
  Future<void> restoreCryptoState(StoredCryptoState state) async =>
      restoredCryptoStates.add(state);

  @override
  void confirmPolicyPersisted(Uint8List signedPolicy, {required bool stored}) =>
      policyConfirmations.add((signedPolicy: signedPolicy, stored: stored));

  /// Every [addChannelKeys] call verbatim (T111) — the maps above only keep
  /// the non-null values, which cannot tell a COMPLETE registration from one
  /// that silently dropped the garlic session.
  final List<
    ({
      String channelId,
      List<int>? channelSecret,
      String? ownDisplayName,
      List<int>? counterpartOhId,
      String? counterpartOhEndpoint,
      List<OHDescriptor>? counterpartOhSet,
      String? ratchetState,
      Map<String, int>? sessionTags,
      String? pendingRgbHex,
    })
  >
  channelRegistrations = [];

  /// Channel ids [ensureOhRedundancy] was asked to top up (T111: nothing in
  /// the app should do that any more — the worker owns it).
  final List<String> ohRedundancyCalls = [];

  @override
  Future<LoopbackResult> runLoopbackTest(String channelId) async {
    return const LoopbackResult.ok(roundtripMs: 42, hopCount: 0);
  }

  /// Report returned by [runChannelDoctor]; overridable per test.
  ChannelDoctorReport doctorReport = const ChannelDoctorReport([
    DoctorStage(
      name: 'Host node reachable',
      status: DoctorStatus.ok,
      durationMs: 1,
      detail: 'Connected to fake-node (handshake verified).',
    ),
    DoctorStage(
      name: 'Loopback self-test',
      status: DoctorStatus.ok,
      durationMs: 42,
      detail: 'Round trip in 0.0 s via 0 relay hop(s).',
    ),
  ]);

  /// Number of times [runChannelDoctor] was invoked.
  int doctorRunCount = 0;

  @override
  Future<ChannelDoctorReport> runChannelDoctor(String channelId) async {
    doctorRunCount++;
    return doctorReport;
  }

  /// The time each send named, and whom each group send was limited to.
  final List<int?> sentTimes = [];
  final List<Set<String>?> groupTargets = [];

  /// Members no group send reaches.
  final Set<String> unreachable = {};

  /// Ids which are groups without having been registered here.
  final Set<String> groupIds = {};

  /// One way out, as in the client: a group's sends are recorded apart.
  @override
  Future<String> sendMessage(
    String conversationId,
    MessageBody body, {
    String? messageId,
    int? sentAtMs,
    Set<String>? onlyMemberIds,
  }) async {
    if (groupIds.contains(conversationId) ||
        registeredGroups.any((g) => g.groupId == conversationId)) {
      return _sendToGroup(
        conversationId,
        body,
        messageId: messageId,
        sentAtMs: sentAtMs,
        onlyMemberIds: onlyMemberIds,
      );
    }
    await beforeSend?.call();
    final error = sendError;
    if (error != null) throw error;
    sentMessages.add((
      channelId: conversationId,
      content: body.text,
      messageId: messageId,
    ));
    sentBodies.add(body);
    sentTimes.add(sentAtMs);
    // Echo a caller-supplied id (retry path); otherwise mint a fresh one.
    return messageId ?? 'fake-${sentMessages.length}';
  }

  /// The restore calls in order, to check that the bracket encloses them.
  final List<String> restoreSteps = [];

  @override
  void beginStateRestore() => restoreSteps.add('begin');

  @override
  void completeStateRestore() => restoreSteps.add('complete');

  @override
  Future<void> restoreOutboundHandle(OHRegistration registration) async {
    restoreSteps.add('handle');
    restoredHandles.add(registration);
  }

  @override
  void addChannelKeys(
    String channelId,
    List<int> encryptionKey, {
    List<int>? channelSecret,
    String? ownDisplayName,
    List<int>? counterpartOhId,
    String? counterpartOhEndpoint,
    List<OHDescriptor>? counterpartOhSet,
    required bool isChannelCreator,
    String? ratchetState,
    Map<String, int>? sessionTags,
    String? pendingRgbHex,
  }) {
    restoreSteps.add('channel');
    channelKeys[channelId] = encryptionKey;
    channelCreatorRoles[channelId] = isChannelCreator;
    channelRegistrations.add((
      channelId: channelId,
      channelSecret: channelSecret,
      ownDisplayName: ownDisplayName,
      counterpartOhId: counterpartOhId,
      counterpartOhEndpoint: counterpartOhEndpoint,
      counterpartOhSet: counterpartOhSet,
      ratchetState: ratchetState,
      sessionTags: sessionTags,
      pendingRgbHex: pendingRgbHex,
    ));
    if (ratchetState != null) {
      restoredRatchetStates[channelId] = ratchetState;
    }
    if (sessionTags != null) {
      restoredSessionTags[channelId] = sessionTags;
    }
    if (pendingRgbHex != null) {
      restoredPendingRgbs[channelId] = pendingRgbHex;
    }
  }

  @override
  Stream<StateUpdate> get stateUpdates => stateController.stream;

  /// The names handed over, in order.
  final List<String?> ownNames = [];

  @override
  void setOwnName(String? name) => ownNames.add(name);

  @override
  void restoreNodeScores(List<NodeScore> scores) {
    restoredNodeScores.addAll(scores);
  }

  @override
  Future<void> ensureOhRedundancy(String channelId) async {
    ohRedundancyCalls.add(channelId);
  }

  /// When set, [connectionStatus] returns this stream instead of a single
  /// `connected` — lets a test see whether anyone is still listening.
  Stream<ConnectionStatus>? connectionStatusOverride;

  @override
  Stream<ConnectionStatus> get connectionStatus =>
      connectionStatusOverride ?? Stream.value(ConnectionStatus.connected);

  @override
  Stream<int> get peerCountStream => Stream.value(1);

  @override
  Stream<PeerStatsSnapshot> get peerStatsStream => const Stream.empty();

  @override
  Future<void> connect() async {}

  @override
  Future<void> disconnect() async {
    await incomingController.close();
    await stateController.close();
  }

  @override
  Future<void> addPeer(String address) async {}

  /// Lifecycle signal counters (T26).
  int pauseCount = 0;
  int resumeCount = 0;

  @override
  void onPause() {
    pauseCount++;
  }

  @override
  void onResume() {
    resumeCount++;
  }

  /// When set, [registerOutboundHandle] returns a registration built by
  /// this factory (MS08 group tests); otherwise it throws.
  Future<OHRegistration> Function(String? channelId)? ohRegistrationFactory;

  @override
  Future<OHRegistration> registerOutboundHandle({String? channelId}) {
    final factory = ohRegistrationFactory;
    if (factory != null) return factory(channelId);
    throw UnimplementedError('not needed in these tests');
  }

  @override
  Future<List<DecryptedMessage>> fetchMessages(OHRegistration oh) async => [];

  // --- Groups (MS08) ---

  final List<GroupRegistration> registeredGroups = [];
  final List<({String groupId, String content, String? messageId})>
  sentGroupMessages = [];
  final List<({String groupId, List<GroupMemberInfo> members, String? label})>
  rotations = [];
  final List<({String channelId, List<int> handshake})> sentHandshakes = [];
  final List<({String groupId, String label})> sentInfoUpdates = [];
  final List<String> retriedRotations = [];

  /// Whether each rotation would send its boxes at once, in order.
  final List<bool> rotationDeliver = [];

  /// The `storedEpoch` argument of each [retryPendingRotations] call.
  final List<int?> retriedEpochs = [];

  /// When set, [retryPendingRotations] throws this error instead of succeeding.
  Object? retryError;

  /// When set, a group's [sendMessage] throws this error instead of succeeding.
  Object? groupSendError;

  /// When set, [sendGroupHandshake] throws this error instead of succeeding.
  Object? handshakeError;

  /// When set, [rotateGroupKey] throws this error instead of succeeding.
  Object? rotateError;

  @override
  void registerGroup(GroupRegistration registration) {
    restoreSteps.add('group');
    registeredGroups.add(registration);
  }

  final List<String> unregisteredGroups = [];

  final List<OHRegistration> releasedHandles = [];

  @override
  Future<void> releaseOutboundHandle(OHRegistration registration) async {
    releasedHandles.add(registration);
  }

  @override
  Future<void> removeChannel(String channelId) async =>
      removedChannels.add(channelId);

  final removedChannels = <String>[];

  @override
  void unregisterGroup(String groupId) {
    unregisteredGroups.add(groupId);
  }

  Future<String> _sendToGroup(
    String groupId,
    MessageBody body, {
    String? messageId,
    int? sentAtMs,
    Set<String>? onlyMemberIds,
  }) async {
    await beforeSend?.call();
    final error = groupSendError;
    if (error != null) throw error;
    sentGroupMessages.add((
      groupId: groupId,
      content: body.text,
      messageId: messageId,
    ));
    sentTimes.add(sentAtMs);
    groupTargets.add(onlyMemberIds);
    final failed = unreachable.where((m) => onlyMemberIds?.contains(m) ?? true);
    if (failed.isNotEmpty) {
      throw GroupSendException([...failed], null, messageId);
    }
    return messageId ?? 'fake-group-${sentGroupMessages.length}';
  }

  @override
  Future<void> rotateGroupKey(
    String groupId, {
    required List<GroupMemberInfo> members,
    String? label,
  }) async {
    final error = rotateError;
    if (error != null) throw error;
    rotations.add((groupId: groupId, members: members, label: label));
    rotationDeliver.add(!_deferred);
  }

  bool _deferred = false;

  @override
  Future<void> rotateGroupKeyDeferred(
    String groupId, {
    required List<GroupMemberInfo> members,
    String? label,
  }) async {
    _deferred = true;
    try {
      await rotateGroupKey(groupId, members: members, label: label);
    } finally {
      _deferred = false;
    }
  }

  final List<({String groupId, GroupIntent intent})> intents = [];

  /// What [changeGroup] answers.
  GroupChangeResult changeResult = GroupChangeResult.done;

  @override
  Future<GroupChangeResult> changeGroup(
    String groupId,
    GroupIntent intent,
  ) async {
    intents.add((groupId: groupId, intent: intent));
    return changeResult;
  }

  @override
  Future<void> retryPendingRotations(
    String groupId, {
    int? storedEpoch,
    int? storedRevision,
  }) async {
    final error = retryError;
    if (error != null) throw error;
    retriedRotations.add(groupId);
    retriedEpochs.add(storedEpoch);
  }

  final List<({String channelId, List<int>? commit, List<int>? nonce})>
  sentPairings = [];

  /// When set, [sendPairing] throws this error instead of succeeding.
  Object? pairingError;

  @override
  Future<void> sendPairing(
    String channelId, {
    List<int>? commit,
    List<int>? nonce,
  }) async {
    final error = pairingError;
    if (error != null) throw error;
    sentPairings.add((channelId: channelId, commit: commit, nonce: nonce));
  }

  @override
  Future<void> sendGroupHandshake(String channelId, List<int> handshake) async {
    final error = handshakeError;
    if (error != null) throw error;
    sentHandshakes.add((channelId: channelId, handshake: handshake));
  }

  @override
  Future<void> sendGroupInfoUpdate(String groupId, String label) async {
    sentInfoUpdates.add((groupId: groupId, label: label));
  }
}
