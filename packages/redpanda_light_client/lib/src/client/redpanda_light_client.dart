import 'dart:async';
import 'dart:convert';
import 'dart:collection';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart' show mergeSort;
import 'package:meta/meta.dart';

import 'package:redpanda_light_client/src/client/attempt_ways.dart';
import 'package:redpanda_light_client/src/client/lost_mailbox_search.dart';
import 'package:redpanda_light_client/src/client_facade.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/rendezvous_manager.dart';
import 'package:redpanda_light_client/src/crypto/rendezvous_record_format.dart';
import 'package:redpanda_light_client/src/client/crypto_state.dart';
import 'package:redpanda_light_client/src/client/failed_dials.dart';
import 'package:redpanda_light_client/src/client/mailbox_requests.dart';
import 'package:redpanda_light_client/src/client/received_batches.dart';
import 'package:redpanda_light_client/src/crypto/identity/bundle_verifier.dart';
import 'package:redpanda_light_client/src/crypto/identity/fingerprint.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/domain/contact_name_update.dart';
import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:redpanda_light_client/src/domain/crypto_state_update.dart';
import 'package:redpanda_light_client/src/client/rendezvous_timing.dart';
import 'package:redpanda_light_client/src/crypto/group_control.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/group_intents.dart';
import 'package:redpanda_light_client/src/crypto/group_ledger.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v3.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v4.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/crypto/pairing.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/pairing_received.dart';
import 'package:redpanda_light_client/src/diagnostics/diag_catalogue.dart';
import 'package:redpanda_light_client/src/diagnostics/rp_diag.dart';
import 'package:redpanda_light_client/src/logging/logger.dart';
import 'package:redpanda_light_client/src/domain/channel_doctor_report.dart';
import 'package:redpanda_light_client/src/domain/decrypted_message.dart';
import 'package:redpanda_light_client/src/domain/garlic_session_update.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/loopback_result.dart';
import 'package:redpanda_light_client/src/domain/oh_fetch_status.dart';
import 'package:redpanda_light_client/src/domain/oh_mailbox_update.dart';
import 'package:redpanda_light_client/src/domain/plain_reason.dart';
import 'package:redpanda_light_client/src/domain/rendezvous_state_update.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/counterpart_oh_update.dart';
import 'package:redpanda_light_client/src/domain/reverse_garlic_block.dart';
import 'package:redpanda_light_client/src/domain/routing_ack.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'package:redpanda_light_client/src/domain/sign.dart';
import 'package:redpanda_light_client/src/domain/sign_received.dart';
import 'package:redpanda_light_client/src/domain/picture_reference.dart';
import 'package:redpanda_light_client/src/domain/reaction.dart';
import 'package:redpanda_light_client/src/domain/picture_updates.dart';
import 'package:redpanda_light_client/src/crypto/picture_pieces.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/garlic/ack_tag_store.dart';
import 'package:redpanda_light_client/src/garlic/entry_choice.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/garlic/hop_selector.dart';
import 'package:redpanda_light_client/src/garlic/onion_router.dart';
import 'package:redpanda_light_client/src/garlic/onion_router_v23.dart';
import 'package:redpanda_light_client/src/garlic/onion_router_v24.dart';
import 'package:redpanda_light_client/src/garlic/node_scorer.dart';
import 'package:redpanda_light_client/src/garlic/bundle_hop_selector.dart';
import 'package:redpanda_light_client/src/garlic/rgb_builder.dart';
import 'package:redpanda_light_client/src/streams/seeded_stream.dart';
import 'package:redpanda_light_client/src/garlic/session_tag_store.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart'
    hide RoutingAck;
import 'package:redpanda_light_client/src/models/connection_status.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';

import 'package:redpanda_light_client/src/peer_repository.dart';
import 'package:redpanda_light_client/src/models/peer_stats.dart';
import 'package:redpanda_light_client/src/models/peer_stats_snapshot.dart';

import 'package:redpanda_light_client/src/network/seed_pins.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:redpanda_light_client/src/network/v24/handshake.dart';
import 'package:redpanda_light_client/src/network/v24/handshake_failure.dart';
import 'package:redpanda_light_client/src/network/v24/hop_bundles.dart';
import 'package:redpanda_light_client/src/network/v24/link24.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:redpanda_light_client/src/network/v24/link_renewal.dart';
import 'package:redpanda_light_client/src/network/v24/link_terms.dart';

export 'package:redpanda_light_client/src/client_facade.dart'
    show RedPandaClientMessages;

/// Whether a sealed rotation [box] is too large for one packet. One that
/// stays pending marks a group too large for its last key change (T236).
bool isOversizeRotationBox(
  List<int> box, [
  OnionBudgets budgets = const OnionBudgets23(),
]) => box.length > budgets.maxPayload(RedPandaLightClient.defaultHopCount);

/// The implementation of the RedPanda Light Client.
/// Manages network connections, encryption, and routing.
class RedPandaLightClient implements RedPandaClient {
  // Wire command bytes this class sends or matches responses by. Mirrors of
  // redpandaj `im.redpanda.core.Command`; checked against the wire registry by
  // test/unit/command_bytes_test.dart (TD091).
  static const int _cmdFlaschenpostV2 = 142;
  static const int _cmdOutboundRegisterOhReq = 150;
  static const int _cmdOutboundRegisterOhRes = 151;
  static const int _cmdOutboundFetchReq = 152;
  static const int _cmdOutboundFetchRes = 153;
  static const int _cmdOutboundAckFetchReq = 156;
  static const int _cmdOutboundAckFetchRes = 157;
  static const int _cmdOutboundSubscribeReq = 159;
  static const int _cmdOutboundSubscribeRes = 160;
  static const int _cmdOutboundNotify = 161;

  final NodeId selfNodeId;
  final KeyPair selfKeys;

  final _connectionStatusController =
      StreamController<ConnectionStatus>.broadcast();
  final _peerCountController = StreamController<int>.broadcast();

  /// Bootstrap nodes of the v23 test network. Tests and local setups inject
  /// their own list via the `seeds` parameter.
  ///
  /// Fixed IP literals (T158), so that finding the network never depends on
  /// a DNS record. Host names remain valid in an injected `seeds` list: an
  /// unresolvable name only costs that one dial (it lands in backoff), and
  /// the alias dedup in [_runConnectionCheck] keeps a name and its own IP
  /// from being dialled as two connections to the same node.
  static const List<String> defaultSeeds = [
    '5.75.137.166:59558',
    '46.224.156.238:59558',
  ];

  /// Upper bound for one alias-dedup DNS lookup. A resolver that hangs (no
  /// network, captive portal) must not hold up the dials of the candidates
  /// after it in the same connection check, e.g. an IP seed.
  static const Duration lookupTimeout = Duration(seconds: 2);

  /// DNS resolution used by the alias dedup; injectable for tests.
  final Future<List<InternetAddress>> Function(String host) _lookup;

  final SocketFactory _socketFactory;
  final PeerRepository _peerRepository;
  final Map<String, ActivePeer> _peers = {};

  /// Addresses picked for a dial by a [_runConnectionCheck] that has not put
  /// its [ActivePeer] into [_peers] yet.
  ///
  /// [_runConnectionCheck] awaits a DNS lookup (`_resolveEndpoint`) between
  /// choosing a candidate and registering the
  /// peer, and it runs from three places at once: the constructor's
  /// `load().then(...)`, [connect], and the 3 s timer. Without this set a
  /// second check re-picks an address whose dial is still inside that await
  /// window — `_peers.containsKey` is still false — and the client opens two
  /// parallel connections with the same node identity. The node then hits its
  /// TD020 branch (redpandaj#276, `ConnectionHandler.setupConnection`),
  /// disconnects the duplicate, and `_peers[address]` may be left holding
  /// exactly the ActivePeer that was dropped: `isEncryptionActive` was true a
  /// moment earlier, yet `sendMessage` throws "no active peer available"
  /// (T78 — reproduced by pinning the e2e suite to two cores).
  final Set<String> _dialsInFlight = {};

  /// The `ip:port` endpoints each address resolved to the last time the dial
  /// loop looked at it (dialled or skipped as alias) — T154.
  ///
  /// For an address in [_peers] the entry is written in the same synchronous
  /// step that inserts the peer, so two overlapping checks cannot both miss
  /// each other: whichever finishes its lookup second sees the first one's
  /// endpoints. Resolving at dial time instead of on every check also keeps
  /// a connected hostname peer from costing a DNS query per 3 s tick.
  /// [_livePeerFor] uses the entries to find the connection that serves an
  /// endpoint under its other name (an OH host known by IP, reached under a
  /// host name). Bounded by the peer repository's address set.
  final Map<String, Set<String>> _resolvedEndpoints = {};

  /// Retry delay for an address skipped as alias of a live connection: short
  /// and fixed (no exponential growth), so the alias is dialled soon after
  /// the connection it aliases is lost.
  static const Duration aliasRetryDelay = Duration(seconds: 10);

  Timer? _connectionTimer;
  ConnectionStatus _currentStatus = ConnectionStatus.disconnected;

  /// Set once [disconnect] has run its terminal shutdown. A
  /// [RedPandaLightClient] is single-use: guards against reusing a
  /// disconnected instance (see [connect]/[disconnect] for the contract).
  bool _disconnected = false;

  // Configuration
  static const int maxConnections = 5;
  static const int coreSlots = 3;
  static const int roamingSlots = 2;

  /// TCP dial timeout for the default socket factory (see constructor).
  static const Duration connectTimeout = Duration(seconds: 10);

  // State for mobile Optimization
  // bool _isBackgrounded = false; // To be set by flutter lifecycle

  /// Clock behind the retry-backoff and not-connected-log decisions —
  /// exactly [_waitInBackoff], [_handleBackoff] and [_logNotConnected] — and
  /// the age of identity bundles.
  ///
  /// Injectable (constructor parameter `now`, default [DateTime.now]) because
  /// the retry backoff is otherwise only testable by wall-clock waiting: the
  /// dial loop awaits real DNS lookups, so `fake_async` cannot drive it
  /// either (TD079). Tests hand in a variable they advance by hand and get
  /// backoff expiry in microseconds instead of seconds.
  ///
  /// NOT the clock of the whole connection routine: the roaming-rotation age
  /// check in [_runConnectionCheck] still reads [DateTime.now] directly, as do
  /// the polling loop and every duration measured across an await inside one
  /// operation (latency, timeouts). Do not assume a test that pins this clock
  /// has frozen rotation as well.
  final DateTime Function() _now;

  /// Time passed on a clock that never steps.
  final Duration Function() _elapsed;

  static Duration Function() _stopwatchClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  // Backoff state
  final Map<String, DateTime> _nextRetryTime = {};
  final Map<String, int> _retryCounts = {}; // Restored
  final Set<String> _intentionalDisconnects = {};

  bool get isEncryptionActive => _peers.values.any((p) => p.isEncryptionActive);
  bool get isPongSent => _peers.values.any((p) => p.isPongSent);

  /// How long fetchMessages waits for the fetch response (command 153).
  /// Overridable for tests.
  final Duration fetchResponseTimeout;

  /// How often the connection routine runs. Overridable for tests.
  final Duration connectionCheckInterval;

  /// How long a connection may stay without a finished handshake, see
  /// [ActivePeer.handshakeTimeout]. Overridable for tests.
  final Duration handshakeTimeout;

  /// How long a registration, renewal or ack waits for the node's answer.
  /// Overridable for tests.
  final Duration ohResponseTimeout;

  /// T160: timing of the rendezvous read-before-write and pairing lookups.
  final RendezvousTiming _rendezvousTiming;

  /// Items asked for per fetch. After a timeout a mailbox asks for fewer
  /// ([reducedFetchBatchLimit], then one), as a full batch may not fit into
  /// [fetchResponseTimeout] on a slow link; answers double it again, for a
  /// while only up to below the size that failed (T233). All mailboxes of a
  /// host ask for at most [reducedFetchBatchLimit] while one of its fetches
  /// is unanswered.
  static const int fetchBatchLimit = 50;
  static const int reducedFetchBatchLimit = 5;

  /// A protocol-23 answer above this may have been cut: the node fills one up
  /// to 128 KiB with items of up to 64 KiB each. Below the half by the room
  /// for the fields of an item.
  static const int cutFetchAnswerBytes = 63 * 1024;

  /// Follow-up fetches of one mailbox in a row, enough for a full one; after
  /// that the regular poll asks on.
  static const int maxFetchFollowUps = 64;

  /// What the fetches so far tell about each own mailbox; goes with it.
  final Expando<_MailboxFetches> _mailboxFetches = Expando();

  _MailboxFetches _fetchesOf(OHRegistration oh) =>
      _mailboxFetches[oh] ??= _MailboxFetches();

  /// Unanswered fetches per node (id, else address), over all its mailboxes.
  final Map<String, _Unanswered> _hostFetches = {};

  /// Connections that were up when opening the app last ended the pauses (see
  /// [onResume]).
  final Expando<bool> _openedBeforeResume = Expando();

  /// How long after opening the app has ended the pauses it does so again: the
  /// longest pause of a node, so that opening it often adds at most one attempt
  /// in that time.
  static const Duration resumeLiftInterval = _Unanswered.hostPauseCap;

  /// When [onResume] last ended the pauses, on [_now]: unlike [_elapsed], it
  /// goes on while the device sleeps.
  DateTime? _lastLift;

  /// Fetches left unanswered so far; numbers them (see [_Unanswered.latest]).
  int _unansweredFetches = 0;

  static String _hostKey(ActivePeer peer) =>
      peer.discoveredNodeId ?? peer.address;

  /// How long after our own redial the absence of a host does not count
  /// towards the mailbox failover.
  static const Duration redialGrace = Duration(seconds: 10);

  /// Number of garlic relay hops sendMessage aims for (MS04).
  static const int defaultHopCount = 3;

  /// Selects garlic relay hops from the peer repository (MS04).
  late final HopSelector _hopSelector;

  /// Builds Reverse Garlic Blocks for outgoing messages (MS05).
  late final RgbBuilder _rgbBuilder;

  /// Chooses the hops of the send paths and builds their packets.
  late final OnionRouter _onion;

  /// Outstanding session tags issued with our RGBs (MS05): single-use
  /// correlation of tagged replies fetched from our OH mailboxes.
  final SessionTagStore _sessionTagStore = SessionTagStore();

  /// Latest unused RGB received from the channel partner, per channel id
  /// (MS05). Replaced by every newer one — each message carries a fresh RGB
  /// (OQ 2: one per message), so only the newest is worth keeping.
  final Map<String, ReverseGarlicBlock> _pendingRgbs = {};

  /// Channel ids this worker already holds live state for (T111).
  ///
  /// The worker is the SINGLE owner of channel/crypto state: the first
  /// [addChannelKeys] for a channel adopts the persisted snapshot the app
  /// layer hands over, every later call is a re-registration that may only
  /// fill gaps — it can never move the ratchet, the garlic session, the
  /// rendezvous name or the partner's mailbox set backwards. Enforced in
  /// [addChannelKeys] rather than promised in a doc comment.
  ///
  /// Cleared by [disconnect] together with the state it guards.
  final Set<String> _restoredChannels = {};

  @visibleForTesting
  Map<String, int> sessionTagsForTesting(String channelId) =>
      _sessionTagStore.tagsForChannel(channelId);

  /// Whether this worker already holds live state for [channelId] (T111) —
  /// i.e. whether a further [addChannelKeys] would be a re-registration.
  bool knowsChannel(String channelId) => _restoredChannels.contains(channelId);

  /// Hop count of the most recent sendMessage (0 = direct MS02b deposit).
  /// Diagnostic only — used by tests to assert the garlic path was taken.
  int lastSendHopCount = 0;

  /// True when the most recent sendMessage traveled a reverse-garlic reply
  /// path (CMD_DELIVER_TAGGED over the partner's RGB hops). Diagnostic only.
  bool lastSendViaRgb = false;

  /// Shape of the reply path (RGB) the most recent sendMessage embedded:
  /// closed by our mailbox host, the pre-T162 shape ending at the last relay
  /// (no host identity from a handshake, or the payload too large for the
  /// host-closed one), or none. Diagnostic only (T162 review F5).
  OwnReplyPathShape lastOwnRgbShape = OwnReplyPathShape.none;

  /// True when the most recent sendMessage requested an R-ACK
  /// (CMD_DELIVER_ACKED with return path, MS06). Diagnostic only.
  bool lastSendAckRequested = false;

  /// Outstanding R-ACK expectations: ack tag → message + hops (MS06).
  final AckTagStore _ackTagStore = AckTagStore();

  /// T44: channel-rendezvous state (publish/refresh + recovery merge logic).
  late final RendezvousManager _rendezvous = RendezvousManager(
    protocol24
        ? const RendezvousRecordFormat24()
        : const RendezvousRecordFormat23(),
  );

  /// T44: outstanding `record_lookup` answers, ack session-tag hex → the
  /// channel that issued the lookup. The reverse-garlic answer arrives as a
  /// tagged mail item in our own OH mailbox and is correlated here, ahead of
  /// the R-ACK / channel-reply tag checks.
  final Map<String, ({String channelId, int askedAtMs})> _recordLookupTags = {};

  /// T44: how long a record-lookup ack tag stays outstanding before it is
  /// evicted (an answer is always sent, so this only bounds a lost packet).
  static const Duration _recordLookupTtl = Duration(minutes: 5);
  final Map<String, DateTime> _recordLookupTagCreatedAt = {};

  /// R-ACK-based node reliability (MS06); feeds the hop selector.
  late final NodeScorer _nodeScorer = NodeScorer(now: _now);
  late final FailedDials _failedDials = FailedDials(_now);

  /// No R-ACK within this window counts as a routing failure (MS06). Three
  /// polling cycles: the R-ACK has to travel its return path and wait for
  /// our next mailbox fetch, so the spec's 60 s would misfire routinely.
  static const Duration ackTimeout = Duration(seconds: 90);

  /// Registered groups by group id (MS08).
  final Map<String, _GroupState> _groups = {};

  /// Cap on buffered unknown-epoch items per group (Decision 10) — a
  /// malicious or broken peer must not grow the buffer unboundedly.
  static const int maxPendingGroupItems = 256;

  /// Mailboxes given up with their group; a running pass may still hold one.
  final Expando<bool> _givenUp = Expando();

  /// How often [unregisterGroup] or [removeChannel] was called, by id. Work
  /// which awaits compares it to tell whether what it works for is gone.
  final Map<String, int> _unregistrations = {};

  /// Whether [group] was unregistered while something was working on it.
  bool _isGone(_GroupState group) => !identical(_groups[group.groupId], group);

  /// Runtime switch for protocol 24, off by default. On means the client
  /// speaks protocol 24 only, off protocol 23 only. On, it dials nobody before
  /// [cryptoReady], and never without a root to trust. Garlic hops and their
  /// keys then come from verified key bundles alone.
  final bool protocol24;

  /// The identities expected at pinned addresses (see [SeedPins.parse]); read
  /// only with [protocol24] on.
  late final SeedPins _pins;

  /// What protocol-24 connections are dialled with; null until [cryptoReady].
  Dial24? _dial24;
  StreamSubscription<AppliedPolicy>? _policyChanges;

  /// Fetches the key bundles of possible hops; null until [cryptoReady].
  HopBundles<ActivePeer>? _hopBundles;

  @visibleForTesting
  HopBundles<ActivePeer>? get hopBundlesForTesting => _hopBundles;

  /// Chooses hops from those bundles; null until [cryptoReady].
  BundleHopSelector? _bundleHops;

  /// False only in tests that rule out relay hops.
  final bool _relayHops;

  @visibleForTesting
  BundleHopSelector? get bundleHopsForTesting => _bundleHops;

  /// The verified, unexpired and policy-accepted key bundles known now; empty
  /// without [protocol24].
  Map<Fingerprint, VerifiedBundle> get hopBundles =>
      _hopBundles?.view ?? const {};

  /// Makes connections anew after a new policy; null until [cryptoReady].
  LinkRenewal<ActivePeer>? _renewal;

  /// How long a mailbox host may be away for its renewal without that counting
  /// towards the failover: what is under way, then the dial.
  static const Duration renewalGrace = Duration(seconds: 25);

  /// How long a handshake waits for the judgement of a policy of the node,
  /// which goes on behind it.
  static const Duration policyWait = Duration(seconds: 3);

  /// Policies of nodes that may wait for their judgement at once.
  static const int maxPoliciesWaiting = 4;
  int _policiesWaiting = 0;

  /// For this long after a policy took effect, the end of a connection is not
  /// held against its node: nodes close and re-sign then.
  static const Duration policyGrace = Duration(minutes: 5);
  DateTime? _policyAppliedAt;

  /// The identity last authenticated behind an address in this run.
  final Map<String, Fingerprint> _identities = {};

  /// The node id (hex) at [address]: the one authenticated there in this run
  /// (protocol 24), else the stored one.
  String? _knownNodeId(String address) {
    final proven = _identities[address];
    return proven == null
        ? _peerRepository.getPeer(address)?.nodeId
        : _hexEncode(proven.bytes.sublist(0, NodeId.length));
  }

  final Set<String> _identityChangeSaid = {};

  DateTime? _lastPinLine;
  DateTime? _lastSuiteLine;
  bool _redialScheduled = false;
  final TimerFactory? _createTimer;

  /// Content of a `redpanda-policy-root` file naming a test root for the
  /// signed crypto policy, or null. For tests and the lab only; the app never
  /// sets it. Read only with [protocol24] on.
  final String? testRootJson;

  /// The signed policy and the identity bundles; null without [protocol24] or
  /// without a root to trust.
  ClientCryptoState? _cryptoState;

  @override
  bool get keepsCryptoState => _cryptoState != null;

  /// Completes once the crypto policy in effect is known, which needs
  /// [restoreCryptoState]; at once if [keepsCryptoState] is false.
  Future<void> get cryptoReady => _cryptoState?.ready ?? Future.value();

  @visibleForTesting
  BundleVerifier? get bundleVerifier => _cryptoState?.bundles;

  @override
  Future<void> restoreCryptoState(StoredCryptoState state) async =>
      _cryptoState?.restore(state);

  @override
  void confirmPolicyPersisted(Uint8List signedPolicy, {required bool stored}) {
    final confirmed = _cryptoState?.confirmPersisted(
      signedPolicy,
      stored: stored,
    );
    if (confirmed != null) unawaited(confirmed);
  }

  /// Hands in a `SignedPolicy` from anybody, see [PolicyService.accept].
  Future<PolicyResult> acceptPolicy(List<int> signedPolicy) async =>
      await _cryptoState?.accept(signedPolicy) ??
      const PolicyResult(PolicyDecision.notStored, 0);

  /// [acceptPolicy] as a handshake sees it: not read while too many wait, and
  /// [PolicyDecision.notStored] if it takes too long, with no epoch in both
  /// cases.
  Future<PolicyResult> _acceptFromNode(Uint8List signedPolicy) {
    const unjudged = PolicyResult(PolicyDecision.notStored, 0);
    final answer = Completer<PolicyResult>();
    final timer = (_createTimer ?? Timer.new)(policyWait, () {
      if (!answer.isCompleted) answer.complete(unjudged);
    });
    unawaited(
      _judgePolicy(signedPolicy)
          .then(
            (result) {
              if (!answer.isCompleted) answer.complete(result);
            },
            onError: (Object e, StackTrace stack) {
              if (!answer.isCompleted) answer.completeError(e, stack);
            },
          )
          .whenComplete(timer.cancel),
    );
    return answer.future;
  }

  /// [acceptPolicy] for bytes of a node: not read while too many wait.
  Future<PolicyResult> _judgePolicy(Uint8List signedPolicy) async {
    if (_policiesWaiting >= maxPoliciesWaiting) {
      return const PolicyResult(PolicyDecision.notStored, 0);
    }
    _policiesWaiting++;
    try {
      return await acceptPolicy(signedPolicy);
    } finally {
      _policiesWaiting--;
    }
  }

  /// Waits for the policy in effect, which protocol 24 dials with.
  void _openProtocol24() {
    final state = _cryptoState;
    if (state == null) {
      RpLog.info('protocol 24: no root to trust, not connecting');
      return;
    }
    state.ready.then(
      (_) {
        if (_disconnected) return;
        _dial24 = Dial24(
          environment: HandshakeEnvironment(
            registry: crypto.registry,
            currentPolicy: () => state.policy!.current,
            acceptPolicy: _acceptFromNode,
            bundles: state.bundles!,
            random: crypto.random,
          ),
          pins: _pins,
          now: _now,
          createTimer: _createTimer,
          judgePolicy: _judgePolicy,
        );
        _renewal = _newRenewal(_dial24!.environment);
        // blocks restored until now were not judged by a policy
        for (final MapEntry(:key, :value) in Map.of(_pendingRgbs).entries) {
          if (!_replyBlockUsable(value)) _dropReplyBlock(key);
        }
        _hopBundles = HopBundles(
          bundles: state.bundles!,
          unixSeconds: () => _now().millisecondsSinceEpoch ~/ 1000,
          elapsed: _elapsed,
          createTimer: _createTimer ?? Timer.new,
          dailyLimit: crypto.registry.bundleLimits.fetchesPerConnectionAndDay,
          // the only identity a light client has
          isOwn: (fingerprint) =>
              _hexEncode(fingerprint.bytes.sublist(0, NodeId.length)) ==
              selfNodeId.toHex(),
          usable: (peer) => peer.canSendCommands,
          send: (peer, body) =>
              peer.sendCommand(Command24.keyBundleRequest.byte, body),
        );
        final hopBundles = _hopBundles!;
        _bundleHops = BundleHopSelector(
          _hopSelector,
          registry: crypto.registry,
          suiteOrder: () => state.policy!.current.preferenceOrder(Layer.onion),
          bundles: () => hopBundles.view,
          connectedNodes: () => hopBundles.connectedNodes,
          namedBy: hopBundles.namedBy,
          relays: _relayHops,
        );
        _policyChanges = state.policy!.changes.listen((_) {
          _policyAppliedAt = _now();
          _nextRetryTime.clear();
          _retryCounts.clear();
          for (final peer in List.of(_peers.values)) {
            peer.policyChanged();
          }
          _renewal?.policyChanged();
          _hopBundles?.policyChanged();
          for (final peer in _sendablePeers.toList()) {
            _renewal?.consider(peer);
          }
          _redialSoon();
        });
        _runConnectionCheck();
      },
      onError: (Object _) {
        RpLog.info('protocol 24: no crypto policy, not connecting');
      },
    );
  }

  LinkRenewal<ActivePeer> _newRenewal(HandshakeEnvironment environment) =>
      LinkRenewal(
        elapsed: _elapsed,
        createTimer: _createTimer ?? Timer.new,
        random: environment.random,
        epoch: () => environment.currentPolicy().epoch,
        judge: (peer) => peer.terms?.judge(
          environment.registry,
          environment.currentPolicy(),
        ),
        addressOf: (peer) => peer.address,
        alive: (peer) =>
            !peer.isDisconnected && identical(_peers[peer.address], peer),
        idle: (peer) => peer.sendIdle && (_responses[peer]?.idle ?? true),
        retire: _retirePeer,
        replace: _replacePeer,
      );

  /// The mailboxes [peer] hosts, also once it is disconnected.
  Iterable<OHRegistration> _hostedBy(ActivePeer peer) {
    // Not [_livePeerFor]: it passes over a disconnected peer.
    final names = _resolvedEndpoints[peer.address] ?? const <String>{};
    return _registeredOHs.where((oh) {
      final endpoint = oh.serverEndpoint;
      if (endpoint == null) return false;
      final wanted =
          _resolvedEndpoints[endpoint] ??
          _literalEndpoint(endpoint) ??
          const {};
      return endpoint == peer.address || wanted.any(names.contains);
    });
  }

  /// The gap until [peer] is back is our own doing and does not count against
  /// its mailboxes, which are fetched then.
  void _noteRenewing(ActivePeer peer) {
    for (final oh in _hostedBy(peer)) {
      _fetchesOf(oh)
        ..redialUntil = _elapsed() + renewalGrace
        ..awaitsHost = true;
    }
  }

  /// [peer] is about to be replaced after a new policy.
  void _retirePeer(ActivePeer peer) {
    _noteRenewing(peer);
    peer.retiring = true;
  }

  /// Whether the policy refuses the connection to [peer]: the node closes such
  /// a one as well, and may come first.
  bool _isRefused(ActivePeer peer) {
    final environment = _dial24?.environment;
    final reason = environment == null || peer.penalized
        ? null
        : peer.terms?.judge(environment.registry, environment.currentPolicy());
    return reason == RenewalReason.suiteRefused ||
        reason == RenewalReason.signaturesRefused;
  }

  /// As [_forceReconnect]: nothing is held against the node.
  void _replacePeer(ActivePeer peer) {
    final address = peer.address;
    _intentionalDisconnects.add(address);
    unawaited(peer.disconnect());
    _nextRetryTime.remove(address);
    _retryCounts.remove(address);
    _redialSoon();
  }

  /// One connection check for all who ask in this turn. A callback of a peer
  /// must not run one itself: a check may be walking the peers right then.
  void _redialSoon() {
    if (_redialScheduled) return;
    _redialScheduled = true;
    scheduleMicrotask(() {
      _redialScheduled = false;
      if (!_disconnected) _runConnectionCheck();
    });
  }

  /// Whether the client can offer a LINK suite at all.
  bool get _canOffer {
    final environment = _dial24!.environment;
    return LinkNegotiator(
      environment.registry,
      environment.currentPolicy(),
    ).offer().isNotEmpty;
  }

  bool _inPolicyGrace() {
    final applied = _policyAppliedAt;
    if (applied == null) return false;
    final since = _now().difference(applied);
    return !since.isNegative && since < policyGrace;
  }

  /// An info line at most once a minute.
  bool _due(DateTime? last) =>
      last == null || _now().difference(last) >= const Duration(minutes: 1);

  /// Books the end of a connection that was not ours to end. [established]:
  /// it had been connected.
  void _noteLost(
    ActivePeer peer, {
    required bool established,
    required DateTime dialledAt,
  }) {
    final address = peer.address;
    // Only of a connection that never came up: what the handshake says about
    // the node, if anything.
    final failure = established ? null : peer.handshakeFailure;
    // an `Alert` is not authenticated, whatever it led to
    final alerted = !established && peer.alerted;
    final refusal = !alerted && (failure?.refusal ?? false);
    final ruled = alerted || failure != null;
    final held = peer.heldEpoch;
    final newer =
        ruled &&
        held > 0 &&
        (_dial24?.environment.currentPolicy().epoch ?? 0) > held;
    if (ruled) {
      RpLog.debug(
        'RedPandaLightClient: handshake with $address failed: '
        '${failure?.name ?? 'alert'}',
      );
    }
    if (failure == HandshakeFailure.pinMismatch && _due(_lastPinLine)) {
      _lastPinLine = _now();
      RpLog.info(
        'protocol 24: the node at $address does not have the pinned identity',
      );
    }
    if (failure == HandshakeFailure.noCommonSuite &&
        !newer &&
        _due(_lastSuiteLine)) {
      _lastSuiteLine = _now();
      RpLog.info('protocol 24: no common link suite with a node');
    }
    // our policy moved on meanwhile: dial again at once, nothing is held
    // against anybody
    if (newer) {
      _redialSoon();
      return;
    }
    // Before the node has authenticated itself nothing is stored about it,
    // and a refusal by suite, bundle or policy is no fault of anybody.
    if (refusal || _inPolicyGrace()) {
      _handleBackoff(address);
      return;
    }
    // a penalty for a policy, held in memory only
    if (peer.penalized) {
      _noteFailedDial(address, since: dialledAt);
      _handleBackoff(address);
      return;
    }
    if (!established) {
      _noteFailedDial(address, since: dialledAt);
    } else if (!_disconnected) {
      _failedDials.lost(address, nodeId: peer.discoveredNodeId);
    }
    if (ruled) {
      _handleBackoff(address);
    } else {
      _recordConnectionFailure(address);
    }
  }

  /// Whether another node answers at the address of [peer] than before, which
  /// is also said once per address.
  bool _noteIdentity(ActivePeer peer) {
    final found = peer.identity;
    if (found == null) return false;
    final known = _identities[peer.address];
    _identities[peer.address] = found;
    if (known == null || known == found) return false;
    if (_identityChangeSaid.add(peer.address)) {
      RpLog.info(
        'protocol 24: a known address answers with another node identity',
      );
    }
    return true;
  }

  ClientCryptoState? _createCryptoState(Duration persistTimeout) {
    if (!protocol24) return null;
    final registry = crypto.registry;
    final text = testRootJson;
    final root = EmbeddedRoot.choose(
      () => EmbeddedRoot.embedded(registry),
      () => text == null ? null : parsePolicyRoot(registry, text),
    );
    if (root == null) return null;
    return ClientCryptoState(
      registry,
      root,
      _emitState,
      unixSeconds: () => _now().millisecondsSinceEpoch ~/ 1000,
      persistTimeout: persistTimeout,
    );
  }

  RedPandaLightClient({
    required this.selfNodeId,
    required this.selfKeys,
    List<String> seeds = defaultSeeds,
    this.protocol24 = false,
    this.testRootJson,
    // Read only with [protocol24] on; see [SeedPins.parse]. Unreadable pins,
    // and pins that leave a seed unchecked, are an [ArgumentError].
    String seedPins = '',
    // Timers of the protocol-24 connections (tests).
    this._createTimer,
    // How long the app has to confirm that it stored a crypto policy.
    Duration policyPersistTimeout = const Duration(seconds: 10),
    SocketFactory? socketFactory,
    // Injectable repository for testing? For now we create it.
    PeerRepository? peerRepository,
    this.fetchResponseTimeout = const Duration(seconds: 10),
    this.ohResponseTimeout = const Duration(seconds: 10),
    this.connectionCheckInterval = const Duration(seconds: 3),
    this.handshakeTimeout = ActivePeer.handshakeTimeout,
    // T160: hold/pairing-lookup timing (tests pass short durations).
    RendezvousTiming? rendezvousTiming,
    // Extra predicate for garlic hop candidates (tests pin local nodes);
    // protocol 23 only.
    bool Function(PeerStats peer)? hopCandidateFilter,
    // False: no relays at all, on both protocols (tests that kill nodes).
    bool relayHops = true,
    // Clock for the connection routine's time-based decisions (see [_now]).
    DateTime Function()? now,
    // Monotonic clock for abandoned response slots (see [_ResponseQueue]),
    // expired targets (see [_expiredTargets]) and pauses between fetches
    // (see [_Unanswered]).
    Duration Function()? elapsed,
    // DNS resolution for the alias dedup (see [_lookup]).
    Future<List<InternetAddress>> Function(String host)? lookup,
  }) : _rendezvousTiming = rendezvousTiming ?? RendezvousTiming(),
       _now = now ?? DateTime.now,
       _elapsed = elapsed ?? _stopwatchClock(),
       _lookup = lookup ?? InternetAddress.lookup,
       _socketFactory =
           socketFactory ??
           // The explicit timeout matters (T27): without one, a dial started
           // while the network is down hangs for the OS SYN timeout (~2 min
           // on Linux/Android). The hanging ActivePeer occupies its _peers
           // slot, _runConnectionCheck skips occupied addresses, and no
           // fresh dial happens until the OS gives up — post-airplane-mode
           // reconnects took ~2 min even though the network was back.
           ((h, p) => Socket.connect(h, p, timeout: connectTimeout)),
       _relayHops = relayHops,
       _peerRepository = peerRepository ?? InMemoryPeerRepository() {
    _pins = protocol24
        ? (SeedPins.parse(seedPins)..requirePinned(seeds))
        : SeedPins.none;
    _hopSelector = HopSelector(
      _peerRepository,
      // on protocol 24 no stored key is one of a checked key bundle
      candidateFilter: relayHops
          ? hopCandidateFilter ?? (protocol24 ? (_) => false : null)
          : (_) => false,
      nodeScorer: _nodeScorer,
      // a peer list proves no identity
      nodeIdAt: protocol24
          ? (address) => switch (_identities[address]) {
              final proven? => _hexEncode(
                proven.bytes.sublist(0, NodeId.length),
              ),
              null => null,
            }
          : null,
      softExclude: _ownMailboxHosts,
      dialFailing: _failedDials.failing,
      // on protocol 23 a failed dial alone does not put a node aside
      downNodes: () => _failedDials.downNodes(failedDialsToo: protocol24),
      connectedNodeIds: () => {
        for (final peer in _sendablePeers) ?peer.discoveredNodeId,
      },
    );
    _rgbBuilder = RgbBuilder(_hopSelector);
    _onion = protocol24
        ? OnionRouter24(
            hops: () => _bundleHops,
            policy: () => _cryptoState?.policy?.current,
            now: _now,
          )
        : OnionRouter23(_hopSelector);
    _cryptoState = _createCryptoState(policyPersistTimeout);
    if (protocol24) _openProtocol24();
    _peerRepository.load().then((_) {
      _peerRepository.addAll(seeds);
      // Fast boot: Trigger immediate check after load
      _runConnectionCheck();
    });
  }

  /// Called when app goes to background
  @override
  void onPause() {
    // _isBackgrounded = true;
    _peerRepository.save();
    // Maybe reduce timer frequency?
    _connectionTimer?.cancel();
    _connectionTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _runConnectionCheck(),
    );
  }

  /// Called when app resumes
  @override
  void onResume() {
    // _isBackgrounded = false;
    _connectionTimer?.cancel();
    _connectionTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _runConnectionCheck(),
    );
    _runConnectionCheck(); // Immediate
    // Whoever opens the app does not, once per [resumeLiftInterval], wait out a
    // pause in asking, nor one that a connection from before may still cause: it can be half
    // open, or a fetch on it may have been waiting since before.
    final now = _now();
    final last = _lastLift;
    // A negative difference: the clock was set back, so it tells nothing.
    final since = last == null ? null : now.difference(last);
    if (since == null || since.isNegative || since >= resumeLiftInterval) {
      _lastLift = now;
      for (final peer in _sendablePeers) {
        _openedBeforeResume[peer] = true;
      }
      _resumeAllFetches();
    }
    // T26 (iOS foreground-only reception): catch up NOW instead of on the
    // next poll tick — a resume is chat activity (fast cadence for the
    // activity window) and the first mailbox fetch is pulled forward, so
    // messages that arrived while suspended show up within seconds.
    if (_pollingEnabled) {
      _notePollActivity();
      _schedulePoll(const Duration(seconds: 1));
    }
  }

  @override
  Stream<ConnectionStatus> get connectionStatus =>
      seededStream(() => [_currentStatus], _connectionStatusController.stream);

  @override
  Stream<int> get peerCountStream =>
      seededStream(() => [_sendablePeers.length], _peerCountController.stream);

  /// Currently active peer addresses: handshake done AND transport
  /// encryption active ([ActivePeer.canSendCommands], T156).
  Set<String> get activePeerAddresses =>
      _sendablePeers.map((p) => p.address).toSet();

  /// Currently connecting (handshake or key exchange pending) addresses.
  Set<String> get connectingPeerAddresses => _peers.values
      .where((p) => !p.canSendCommands && !p.isDisconnected)
      .map((p) => p.address)
      .toSet();

  @override
  Stream<PeerStatsSnapshot> get peerStatsStream => seededStream(
    () => [_peerStatsSnapshot()],
    _peerCountController.stream.map((_) => _peerStatsSnapshot()),
  );

  PeerStatsSnapshot _peerStatsSnapshot() => PeerStatsSnapshot(
    allPeers: getDebugPeerStats(),
    activePeerAddresses: activePeerAddresses,
    connectingPeerAddresses: connectingPeerAddresses,
  );

  void _updateStatus(ConnectionStatus status) {
    // Recalculate connected peers
    int connectedCount = _sendablePeers.length;
    _peerCountController.add(connectedCount);

    // Simple aggregation: If ANY connected -> Connected.
    // If ALL disconnected -> Disconnected.
    // Logic:
    // If incoming status is connected -> set global connected.
    // If incoming is disconnected -> Check if others are connected.

    if (status == ConnectionStatus.connected) {
      // Defence in depth (T156): a late "connected" from a peer that already
      // shut down must not flip the aggregate status with nothing sendable.
      if (_sendablePeers.isEmpty) return;
      if (_currentStatus != ConnectionStatus.connected) {
        _currentStatus = ConnectionStatus.connected;
        _connectionStatusController.add(ConnectionStatus.connected);

        // Clear backoff for connected peers
        // Note: The logic here is global status, but we want per-peer reset.
        // Better to do it in the loop or listener?
        // Actually, onStatusChange is called by specific peer.
        // We don't have the peer address here easily unless passed.
        // Let's modify ActivePeer to pass itself or address?
        // Or cleaner: Iterate peers and clear for connected ones.
        for (final entry in _peers.entries) {
          if (entry.value.canSendCommands) {
            _nextRetryTime.remove(entry.key);
            _retryCounts.remove(entry.key);
          }
        }

        // T27: (re-)connected — run a catch-up poll right away instead of
        // waiting for the next scheduled tick (up to 30 s). Deliberately
        // does NOT start the fast-cadence window; a non-empty fetch does.
        // Only a FULL cycle in flight makes this redundant (it fetches every
        // mailbox and re-arms itself); a T167 follow-up fetches just the
        // notified mailboxes and keeps [_nextPollAt], so the catch-up must
        // still be scheduled then.
        if (_pollingEnabled && !_fullCycleInProgress) {
          _schedulePoll(const Duration(seconds: 1));
        }

        // T38: a subscription lives only for its connection, so re-subscribe
        // every handle for real-time Notify on (re-)connect. _peerForHandle
        // routes each subscribe to the handle's own host node (#55).
        _subscribeAllHandles();
      }
    } else if (status == ConnectionStatus.connecting) {
      if (_currentStatus != ConnectionStatus.connected) {
        _currentStatus = ConnectionStatus.connecting;
        _connectionStatusController.add(ConnectionStatus.connecting);
      }
    } else {
      // Check if any peer is connected
      // Same predicate as the connect edge (ActivePeer reports "connected"
      // only once encryption is active, T156): a peer still in its key
      // exchange must not keep the client "connected", or its later connect
      // would not re-run the edge (subscribe, catch-up poll).
      bool anyConnected = _sendablePeers.isNotEmpty;
      if (!anyConnected && _currentStatus != ConnectionStatus.disconnected) {
        _currentStatus = ConnectionStatus.disconnected;
        _connectionStatusController.add(ConnectionStatus.disconnected);
      }
    }
  }

  /// Starts (and maintains) the network connection.
  ///
  /// **Single-use contract (TD015).** A [RedPandaLightClient] is a one-shot
  /// object. [disconnect] is a *terminal* full shutdown — it permanently
  /// closes every broadcast stream controller and clears the OH registry — so
  /// calling [connect] again on the same instance would restore nothing (no
  /// mailbox polling, no incoming events) while the status still flips back to
  /// "connecting"/"connected". That silent half-dead state is the TD015 trap,
  /// so reusing a disconnected client is treated as a programming error and
  /// throws [StateError]; construct a fresh instance instead.
  ///
  /// A brief-offline / reconnect cycle is NOT this method: transient link loss
  /// is handled at the peer level ([_forceReconnect], per-[ActivePeer]
  /// redial) and the app lifecycle uses [onPause]/[onResume], neither of which
  /// tears the client down. The production isolate worker likewise never
  /// reuses a client — it builds a new [RedPandaLightClient] on every respawn.
  @override
  Future<void> connect() async {
    if (_disconnected) {
      throw StateError(
        'RedPandaLightClient.connect() called after disconnect(): this object '
        'is single-use. disconnect() is a terminal shutdown that closes all '
        'stream controllers and clears the OH registry, so it cannot be '
        'reconnected. Construct a new RedPandaLightClient instead. For a '
        'brief-offline cycle, rely on the built-in peer reconnect / '
        'onPause()/onResume() — do not call disconnect().',
      );
    }
    _updateStatus(ConnectionStatus.connecting);
    RpLog.info('RedPandaLightClient: Starting connection routine...');

    _startConnectionRoutine();
  }

  void _startConnectionRoutine() {
    _runConnectionCheck();
    _connectionTimer?.cancel();
    _connectionTimer = Timer.periodic(connectionCheckInterval, (_) {
      _runConnectionCheck();
    });
  }

  /// Timestamp of the last [_logNotConnected] line, for its 15 s throttle.
  DateTime? _lastNotConnectedLog;

  /// Emits one aggregate line every 15 s for as long as the client is not
  /// connected, and nothing at all once it is.
  ///
  /// Called first thing in [_runConnectionCheck], so the numbers are the state
  /// the *previous* cycle left behind — before this one reaps disconnected
  /// peers and fills slots. That is deliberate: it runs on every tick, including
  /// the ones the bad-internet throttle cuts short, and a peer still counted
  /// here that is gone in the next line is itself the interesting detail.
  ///
  /// Counts only, never addresses — that is what keeps it on the info side of
  /// the privacy boundary. Everything the connection routine says about *which*
  /// peer it is dialling goes through [RpLog.debug], which is suppressed by
  /// default and which the isolate worker deliberately does not forward, so a
  /// client that fails to connect produced exactly no evidence: the emulator
  /// gate's `client never connected to the node` (T81/T89b) could not be told
  /// apart from "never dialled", "dialled and got nowhere" and "connected
  /// without the app noticing". These five numbers separate those cases.
  void _logNotConnected() {
    if (_currentStatus == ConnectionStatus.connected) {
      _lastNotConnectedLog = null;
      return;
    }
    final now = _now();
    final last = _lastNotConnectedLog;
    if (last != null && now.difference(last) < const Duration(seconds: 15)) {
      return;
    }
    _lastNotConnectedLog = now;
    final verified = _peers.values.where((p) => p.isHandshakeVerified).length;
    final inBackoff = _nextRetryTime.values.where(now.isBefore).length;
    RpLog.info(
      'RedPandaLightClient: still ${_currentStatus.name} — '
      'known=${_peerRepository.knownAddresses.length} '
      'peers=${_peers.length} verified=$verified '
      'dialsInFlight=${_dialsInFlight.length} inBackoff=$inBackoff',
    );
  }

  Future<void> _runConnectionCheck() async {
    _logNotConnected();
    // nothing to dial with yet
    if (protocol24 && _dial24 == null) return;

    RpLog.debug(
      'RedPandaLightClient: Running connection check. Known peers: ${_peerRepository.knownAddresses.length}',
    );

    // 1. Cleanup disconnected
    _peers.removeWhere((address, peer) {
      if (peer.isDisconnected) {
        RpLog.debug('RedPandaLightClient: Removing disconnected peer $address');
        return true;
      }
      // Also ping active peers periodically
      if (peer.canSendCommands) {
        // If hasn't pinged in 10s, ping
        // We can do this based on timer or here
        peer.ping();
      }
      return false;
    });

    // Nodes hosting one of our own mailboxes (T163). Neither the capacity
    // trim nor the rotation may pick them: fetch, ack, renew and the Notify
    // subscription only work over the connection to exactly that node.
    final mailboxHosts = _ownMailboxHostAddresses();

    bool dialableHost(String address) =>
        !_peers.containsKey(address) &&
        !_dialsInFlight.contains(address) &&
        _livePeerFor(address)?.isDisconnected != false &&
        !_notNow(address);

    // While nothing is usable, one dial goes to a node that hosts none of our
    // mailboxes: unreachable hosts would otherwise take every slot until
    // their dials time out.
    final reserved = _sendablePeers.isNotEmpty
        ? null
        : pickReservedDial(
            candidates: [
              ..._peerRepository.getBestPeers(10).map((p) => p.address),
              ..._peerRepository.knownAddresses.toList()..shuffle(),
            ],
            hosts: mailboxHosts,
            busy: {..._peers.keys, ..._dialsInFlight},
            notNow: _notNow,
          );

    // The reserved dial must not cost a waiting host its slot.
    final limit = connectionLimit(
      peerAddresses: {
        ..._peers.keys,
        if (reserved != null) ..._dialsInFlight,
        if (reserved != null) ...mailboxHosts.where(dialableHost),
      },
      protected: mailboxHosts,
    );

    // 2. Classify Current Peers
    // A. Verify Capacity: trim the worst extra peers, never a mailbox host
    // while an unprotected peer is left.
    if (_peers.length > limit) {
      final victims = pickOverCapacityVictims(
        peers: [
          for (final p in _peers.values)
            (address: p.address, latencyMs: p.averageLatencyMs),
        ],
        protected: mailboxHosts,
        limit: limit,
      );
      for (final address in victims) {
        RpLog.debug(
          'RedPandaLightClient: Over capacity. Disconnecting $address',
        );
        // Not a failure of the node: no score penalty (as for a rotation).
        _intentionalDisconnects.add(address);
        _peers[address]?.disconnect();
      }
    }

    // B. Rotate Roaming Peers
    final victimAddress = pickRotationVictim(
      verifiedPeers: [
        for (final p in _peers.values)
          if (p.isHandshakeVerified)
            (
              address: p.address,
              connectedSince: p.connectedSince,
              score: _peerRepository.getPeer(p.address)?.score ?? 0,
            ),
      ],
      protected: mailboxHosts,
      slotsTaken: _peers.length,
      limit: limit,
      now: DateTime.now(),
    );
    final victim = victimAddress == null ? null : _peers[victimAddress];
    if (victim != null) {
      final age = DateTime.now().difference(victim.connectedSince).inSeconds;
      RpLog.debug(
        'RedPandaLightClient: Rotating ONE roaming peer ${victim.address} (Connected ${age}s). Keeping others. '
        'Own mailbox hosts (never rotated): ${mailboxHosts.toList()..sort()}',
      );
      _intentionalDisconnects.add(victim.address);
      victim.disconnect();
    }

    // Without a LINK suite to offer there is nothing to dial for; the app has
    // been told that an update is required.
    if (protocol24 && !_canOffer) return;

    // 3. Slot Filling
    // Identify Best Candidates from Repository
    // Strategy: Reserve 3 slots for Core (Best), 2 for Roaming (Random/New)
    final int targetCore = 3;

    final candidates = _peerRepository.getBestPeers(10);
    // Dials another check has claimed but not yet put into [_peers] take a
    // slot too.
    int connectedCount = _peers.length + _dialsInFlight.length;

    final toConnect = <String>[];
    // (unless another check has claimed it meanwhile)
    if (reserved != null &&
        connectedCount < limit &&
        !_dialsInFlight.contains(reserved)) {
      toConnect.add(reserved);
      connectedCount++;
    }

    // Own mailbox hosts first: a slot freed by a redial is theirs (T233).
    for (final address in mailboxHosts) {
      if (connectedCount >= limit) break;
      if (!dialableHost(address)) continue;
      toConnect.add(address);
      connectedCount++;
    }

    // A. CORE: Fill up to targetCore with Best Peers
    for (final candidate in candidates) {
      if (connectedCount >= limit) break; // Hard limit
      if (connectedCount >= targetCore && _peers.length >= targetCore) {
        // If we already have enough core-like connections, stop filling from top list
        // Note: _peers.length includes current connections. We need to be careful not to count roaming as core?
        // Actually, we just want to ensure we don't fill ALL slots with candidates.
        // We break if we have reached the "Core" saturation for this loop.
        break;
      }

      if (!_peers.containsKey(candidate.address) &&
          !_dialsInFlight.contains(candidate.address) &&
          !toConnect.contains(candidate.address)) {
        if (_notNow(candidate.address)) continue;
        toConnect.add(candidate.address);
        connectedCount++;
      }
    }

    // Random filling if we still have space (Roaming)
    if (connectedCount < limit) {
      final all = _peerRepository.knownAddresses.toList()..shuffle();
      for (final addr in all) {
        if (connectedCount >= limit) break;
        if (!_peers.containsKey(addr) &&
            !_dialsInFlight.contains(addr) &&
            !toConnect.contains(addr)) {
          if (_notNow(addr)) continue;
          toConnect.add(addr);
          connectedCount++;
        }
      }
    }

    // Nothing to dial and nothing connected: every known address is either
    // occupied or still inside its retry backoff. Nothing left for this cycle.
    //
    // There is deliberately no extra "bad internet" throttle here (TD078).
    // An earlier one set a flag in this branch and made the next ~10 s of
    // checks return immediately. It never fired where it was meant to — after
    // an outage every address sits in backoff, and the flag was gated on
    // *no* address having been skipped for backoff — and switching it on
    // would have been a regression: the 3 s timer keeps ticking either way,
    // so the throttle saves no wakeup and no traffic (this branch does pure
    // in-memory bookkeeping, the dial suppression is entirely the backoff
    // map's work), while it would delay the first redial after a 2 s backoff
    // expires by up to ~9 s — the opposite of what T27 tuned the 30 s backoff
    // cap for. See the outage-cycle test in connection_logic_test.dart.
    if (toConnect.isEmpty && _peers.isEmpty) {
      RpLog.debug('RedPandaLightClient: No peer left to dial this cycle.');
      return;
    }

    // 4. Connect
    // Claim the slots BEFORE the first await: everything below suspends, and a
    // concurrent check must not pick the same address again (see
    // [_dialsInFlight]).
    final claimed = toConnect.toSet();
    _dialsInFlight.addAll(claimed);

    try {
      for (final address in toConnect) {
        final dialledAt = _now();
        try {
          final resolved = await _resolveEndpoint(address);
          if (_disconnected) break; // shut down during the lookup
          // Everything from here to `_peers[address] = peer` is synchronous
          // (see [_resolvedEndpoints]).
          _resolvedEndpoints[address] = resolved;
          if (_isAliasOfConnected(address, resolved)) {
            // E.g. a host-name seed next to its own IP. Park it
            // (without scoring a failure) so a permanent alias does not take
            // a dial slot in every check.
            _nextRetryTime[address] = _now().add(aliasRetryDelay);
            continue;
          }

          var established = false;
          late final ActivePeer peer;
          peer = ActivePeer(
            address: address,
            selfNodeId: selfNodeId,
            selfKeys: selfKeys,
            dial24: _dial24,
            socketFactory: _socketFactory,
            handshakeDeadline: handshakeTimeout,
            onStatusChange: (status) {
              // The client-wide connect edge in [_updateStatus] subscribes
              // every handle; it only fires for the FIRST sendable peer. A
              // mailbox host that (re)connects while other peers stay up
              // needs its own re-subscribe (T163).
              final wasConnected = _currentStatus == ConnectionStatus.connected;
              if (status == ConnectionStatus.connected) {
                established = true;
                _failedDials.connected(address, nodeId: peer.discoveredNodeId);
                _diagConnUp(peer, identityChanged: _noteIdentity(peer));
                _renewal?.consider(peer);
                if (peer.identity case final identity?) {
                  _hopBundles?.connected(peer, identity);
                }
              }
              _updateStatus(status);
              if (status == ConnectionStatus.connected) {
                if (wasConnected) _onPeerConnected(address);
                _fetchAwaited(peer);
              }
            },
            onNodeIdDiscovered: (nodeId, encryptionPublicKey) {
              // An id without a key (protocol 24) does not go next to a
              // stored key: that pair stays as it is, and the proven id is
              // the one in [_identities].
              if (encryptionPublicKey == null &&
                  _peerRepository.getPeer(address)?.encryptionPublicKey !=
                      null) {
                return;
              }
              _peerRepository.updatePeer(
                address,
                nodeId: nodeId,
                encryptionPublicKey: encryptionPublicKey,
              );
            },
            onDisconnect: () {
              _responses.remove(peer)?.close();
              _hopBundles?.closed(peer);
              _failedDials.closed(address);
              _diagConnDown(
                peer,
                intentional: _intentionalDisconnects.contains(address),
              );
              if (_intentionalDisconnects.contains(address)) {
                RpLog.debug(
                  'RedPandaLightClient: Peer $address disconnected intentionally (Rotation). No failure recorded.',
                );
                _intentionalDisconnects.remove(address);
                _handleBackoff(address); // Still backoff to ensure we rotate
              } else if (_isRefused(peer)) {
                // the node was quicker than the renewal
                _noteRenewing(peer);
                _nextRetryTime.remove(address);
                _retryCounts.remove(address);
                _resumeFetchesOf(peer);
                _redialSoon();
              } else {
                _noteLost(peer, established: established, dialledAt: dialledAt);
                if (established) _resumeFetchesOf(peer);
              }
            },
            onBundleHints: (hints) => _hopBundles?.hinted(peer, hints),
            onKeyBundleAnswer: (body) {
              final hopBundles = _hopBundles;
              if (hopBundles != null) unawaited(hopBundles.answer(peer, body));
            },
            onPeersReceived: (peers) {
              RpLog.debug(
                'RedPandaLightClient: Received ${peers.length} peers from $address',
              );
              for (final peer in peers) {
                // Stores identity (node id + X25519 key, MS04) when included.
                _peerRepository.updatePeer(
                  peer.address,
                  nodeId: peer.nodeId,
                  encryptionPublicKey: peer.encryptionPublicKey,
                );
              }
              // Trigger check to potentially fill slots immediately?
              // _runConnectionCheck();
            },
            onPeerListRequested: () {
              // Return top 20 best peers to share. IP literals only: nodes
              // drop gossiped host names (redpandaj
              // Utils.isPlausibleAdvertisedAddress), seeds are local config.
              // Filter before capping so host-name entries (seeds) never
              // eat the 20-slot budget (Copilot review on #129).
              return _peerRepository
                  .getBestPeers(60)
                  .map((p) => p.address)
                  .where(_isIpLiteralAddress)
                  .take(20)
                  .toList();
            },
            onDataReceived: () => _failedDials.heard(address),
            onHandshakeComplete: () {
              _peerRepository.updatePeer(address, isSuccess: true);
              // Clear backoff
              _nextRetryTime.remove(address);
            },
            onLatencyUpdate: (latency) {
              _peerRepository.updatePeer(
                address,
                latencyMs: latency,
                isSuccess: true,
              );
            },
          );
          peer.onCommandResponse = (command, payload) =>
              _handleCommandResponse(peer, command, payload);
          _peers[address] = peer;
          peer.connect(); // Fire and forget (it is async inside)
        } catch (e) {
          RpLog.debug(
            'RedPandaLightClient: Failed to initiate peer $address: $e',
          );
          _diagDialFailed(address, 'init_failed: $e', ageMs: 0, node: null);
          // Same failure bookkeeping as a dropped connection: this peer never
          // reached _peers, so its onDisconnect will never fire and only the
          // backoff armed here keeps the next check from redialling it on the
          // very next 3 s tick.
          _noteFailedDial(address, since: dialledAt);
          _recordConnectionFailure(address);
        } finally {
          // Released in the same synchronous step that inserted into [_peers]
          // (and on the alias-skip / error paths), so there is never a moment
          // where neither map nor set holds the address.
          claimed.remove(address);
          _dialsInFlight.remove(address);
        }
      }
    } finally {
      // Safety net for an unexpected throw before the loop released a claim: a
      // leaked entry would block that address from ever being dialled again.
      // Only what we still hold is released — an address a later check has
      // re-claimed in the meantime is no longer in [claimed].
      _dialsInFlight.removeAll(claimed);
    }
  }

  // --- Helper Methods ---

  /// Connection limit for this cycle (T163 review B): [maxConnections], plus
  /// exactly one extra slot while EVERY regular slot is held by a node that
  /// hosts one of our own mailboxes ([protected]). Those nodes are never
  /// rotated, so without the extra slot nothing would rotate and the client
  /// would stop meeting new nodes. The extra connection is an ordinary
  /// unprotected roaming peer and rotates like one.
  ///
  /// Depends only on which hosts are connected, not on the repository
  /// scores, so it does not flip between two values as latencies move.
  /// Pure; public for tests only.
  static int connectionLimit({
    required Iterable<String> peerAddresses,
    required Set<String> protected,
  }) {
    final hosts = peerAddresses.where(protected.contains).length;
    return hosts >= maxConnections ? maxConnections + 1 : maxConnections;
  }

  /// The dial kept for a node outside [hosts] while no connection is usable,
  /// or null: none of [candidates] can be dialled, or [busy] (connected or
  /// being dialled) already holds such a node. Pure; public for tests only.
  static String? pickReservedDial({
    required Iterable<String> candidates,
    required Set<String> hosts,
    required Set<String> busy,
    required bool Function(String address) notNow,
  }) {
    if (busy.any((a) => !hosts.contains(a))) return null;
    return candidates
        .where((a) => !hosts.contains(a) && !notNow(a))
        .firstOrNull;
  }

  /// The roaming peer the connection check disconnects this cycle, or null.
  ///
  /// Nodes in [protected] (hosting one of our own mailboxes, T163) are never
  /// victims — rotating one away killed its Notify subscription and left
  /// fetches failing until the redial (~4–5 s per message and spurious T21
  /// failovers in the 5-node lab).
  ///
  /// Slots: [coreSlots] stable + [roamingSlots] rotating. A connected host is
  /// pinned just like a core peer, so it uses up core budget first; the core
  /// budget left over goes to the best-scored unprotected peers, every other
  /// unprotected peer is roaming (T163 review B: when hosts filled the
  /// roaming slots, the old "not in the repository's best three" rule left
  /// nothing to rotate). Rotation starts once [slotsTaken] reaches [limit]
  /// (see [connectionLimit]); the victim is the oldest roaming peer
  /// connected for at least [minAge].
  ///
  /// Pure (no client state) so the selection is testable without sockets or
  /// a 10 s wall-clock wait. Public for tests only.
  static String? pickRotationVictim({
    required Iterable<({String address, DateTime connectedSince, double score})>
    verifiedPeers,
    required Set<String> protected,
    required int slotsTaken,
    required int limit,
    required DateTime now,
    Duration minAge = const Duration(seconds: 10),
  }) {
    if (slotsTaken < limit) return null;
    final peers = verifiedPeers.toList();
    final hosts = peers.where((p) => protected.contains(p.address)).length;
    final unprotected =
        peers.where((p) => !protected.contains(p.address)).toList()
          ..sort((a, b) => b.score.compareTo(a.score));
    final coreBudget = max(0, coreSlots - hosts);
    final candidates =
        unprotected
            .skip(coreBudget)
            .where((p) => now.difference(p.connectedSince) >= minAge)
            .toList()
          ..sort((a, b) => a.connectedSince.compareTo(b.connectedSince));
    return candidates.firstOrNull?.address;
  }

  /// Peers the capacity trim disconnects when more than [limit] are open:
  /// everything past the first [limit] after ordering [protected] nodes
  /// first, then lower latency first. A protected node is therefore only
  /// trimmed when there are more protected nodes than [limit].
  /// Pure; public for tests only.
  static List<String> pickOverCapacityVictims({
    required Iterable<({String address, int latencyMs})> peers,
    required Set<String> protected,
    required int limit,
  }) {
    final sorted = peers.toList()
      ..sort((a, b) {
        final hostA = protected.contains(a.address) ? 1 : 0;
        final hostB = protected.contains(b.address) ? 1 : 0;
        if (hostA != hostB) return hostB - hostA;
        return a.latencyMs.compareTo(b.latencyMs);
      });
    return [for (final p in sorted.skip(limit)) p.address];
  }

  /// A peer reached [ActivePeer.canSendCommands] while the client was
  /// already connected (T163). A Notify subscription lives only for its
  /// connection, so every own mailbox this peer hosts is re-subscribed, and
  /// the next poll is pulled forward to collect what arrived while the host
  /// was unreachable — the same two steps the client-wide connect edge in
  /// [_updateStatus] runs for all handles. Before this, a host that
  /// reconnected after the first connect edge (rotation, T33 forced
  /// reconnect, a dropped socket) stayed unsubscribed until the client lost
  /// ALL peers, and its mail arrived only with the poll.
  void _onPeerConnected(String address) {
    final peer = _peers[address];
    if (peer == null || !peer.canSendCommands) return;
    var hosted = 0;
    for (final oh in List.of(_registeredOHs)) {
      final endpoint = oh.serverEndpoint;
      if (endpoint == null || !identical(_livePeerFor(endpoint), peer)) {
        continue;
      }
      _enqueueSubscribe(oh);
      hosted++;
    }
    if (hosted == 0) return;
    // Address only on debug: together with "hosts our mailbox" it is exactly
    // what the privacy boundary keeps off the info level.
    RpLog.info(
      'RedPandaLightClient: a mailbox host reconnected — '
      're-subscribing $hosted handle(s)',
    );
    RpLog.debug('RedPandaLightClient: reconnected mailbox host: $address');
    const catchUp = Duration(seconds: 1);
    final next = _nextPollAt;
    // As above: a follow-up in flight (T167) does not fetch this host's
    // mailboxes, only a full cycle does.
    if (_pollingEnabled &&
        !_fullCycleInProgress &&
        (next == null || next.isAfter(DateTime.now().add(catchUp)))) {
      _schedulePoll(catchUp);
    }
  }

  /// Addresses of the peers hosting our own mailboxes (T163): every
  /// registered, not yet locally expired OH's recorded endpoint plus the
  /// live peer serving it under another name ([_hostAddresses]), and the
  /// target of every registration still waiting for its response
  /// ([_registrationsInFlight]).
  Set<String> _ownMailboxHostAddresses() {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    return {
      for (final oh in _registeredOHs)
        if (oh.serverEndpoint != null && oh.expiresAtMs > nowMs)
          ..._hostAddresses(oh.serverEndpoint),
      ..._registrationsInFlight.keys,
    };
  }

  /// [_ownMailboxHostAddresses] as the connection check sees it. Tests only.
  Set<String> get ownMailboxHostAddressesForTesting =>
      _ownMailboxHostAddresses();

  /// Peer address → number of [registerOutboundHandle] calls currently
  /// waiting on it (T163 review C). Its node is about to host a mailbox, so
  /// it is protected from rotation before the registration lands in
  /// [_registeredOHs] — the register round trip can take up to 10 s, and the
  /// peer it picks (the oldest sendable one) is the preferred rotation
  /// victim.
  final Map<String, int> _registrationsInFlight = {};

  /// Whether [address] is still inside its retry backoff and must not be
  /// dialled in this cycle.
  bool _waitInBackoff(String address) {
    final next = _nextRetryTime[address];
    return next != null && _now().isBefore(next);
  }

  /// Whether [address] must not be dialled in this cycle.
  bool _notNow(String address) =>
      _waitInBackoff(address) || (protocol24 && !_pins.mayDial(address));

  /// Books a dial that began at [since] and never connected; whether it
  /// counts is [FailedDials.dialFailed]'s call.
  void _noteFailedDial(String address, {required DateTime since}) {
    if (!_disconnected) _failedDials.dialFailed(address, since: since);
  }

  /// The peer built for [address], if any (tests).
  @visibleForTesting
  ActivePeer? peerForTesting(String address) => _peers[address];

  @visibleForTesting
  String? knownNodeIdForTesting(String address) => _knownNodeId(address);

  /// The relay scores, to seed round trips (tests).
  @visibleForTesting
  NodeScorer get nodeScorerForTesting => _nodeScorer;

  /// Ends the connection to [address] as the client does by its own choice
  /// (tests).
  @visibleForTesting
  void replacePeerForTesting(String address) => _replacePeer(_peers[address]!);

  /// The nodes to avoid as relays for having gone down (tests).
  @visibleForTesting
  Set<String> get downNodesForTesting => _hopSelector.downNodes!();

  /// [FailedDials.failing] of [address] (tests).
  @visibleForTesting
  bool? dialFailingForTesting(String address) => _failedDials.failing(address);

  /// Records a lost/failed connection to [address]: arms the retry backoff
  /// AND scores the failure against the peer, in that order and in ONE
  /// synchronous step (TD080).
  ///
  /// The order is the contract, not an accident. `updatePeer(isFailure: true)`
  /// is the client's outward "this dial failed" signal; anything that reacts
  /// to it — a repository listener, a connection check kicked off from one —
  /// must already see the backoff, otherwise it immediately re-dials the
  /// address that just failed. Both halves must also stay in the same
  /// synchronous step: an `await` between them reopens the same window.
  /// `connection_logic_test.dart` pins this by re-entering a connection check
  /// from inside the failure report.
  void _recordConnectionFailure(String address) {
    _handleBackoff(address);
    _peerRepository.updatePeer(address, isFailure: true);
  }

  void _handleBackoff(String address) {
    int count = (_retryCounts[address] ?? 0) + 1;
    _retryCounts[address] = count;

    // Exponential backoff: 2s, 4s, 8s...
    // 2 * (2^(count-1))
    // count > 5 already hits the cap; clamping first also keeps the shift
    // from overflowing for an address that fails for hours.
    int seconds = count > 5 ? 30 : 2 * (1 << (count - 1));
    // Cap at 30 s (was 5 min): after a ~1 min outage the old cap made the
    // next reconnect attempt wait up to several minutes — the dominant part
    // of post-airplane-mode delivery delay (T27). A capped attempt is one
    // TCP dial per address per 30 s, negligible traffic/battery.
    if (seconds > 30) seconds = 30;

    _nextRetryTime[address] = _now().add(Duration(seconds: seconds));
    // T180: the backoff of a repeated identical dial failure is as
    // suppressed as the failure itself (see [_diagDialFailed]).
    _diagSyncDialFailState();
    if (_diagSilentBackoff.remove(address)) return;
    RpDiag.emit(DiagEvt.connBackoff, {
      DiagKey.addr: address,
      DiagKey.retry: count,
      DiagKey.waitMs: seconds * 1000,
    });
  }

  // --- Field diagnostics (T180) ---------------------------------------------

  /// Whether [address] hosts one of our own mailboxes (diagnostics only).
  bool _diagIsMailboxHost(String address) =>
      _ownMailboxHostAddresses().contains(address);

  /// Address → class of the dial failure last reported for it (T180). While
  /// an address keeps failing for the same reason, only its FIRST failure is
  /// emitted: offline, every known address fails every ≤30 s for hours, and
  /// that flood would evict the start of the outage from the app's buffer.
  /// Cleared when the address connects or fails differently.
  final Map<String, String> _diagDialFailClass = {};

  /// Suppressed failed dials per address since its last reported failure;
  /// reported on that address's next `conn.up` / differing `conn.down`.
  final Map<String, int> _diagDialFailSuppressed = {};

  /// Addresses whose next `conn.backoff` belongs to a suppressed failure.
  final Set<String> _diagSilentBackoff = {};

  /// Suppressed failed dials since the last `fetch.summary`.
  int _diagSuppressedDials = 0;

  /// [RpDiag.generation] the suppression state above belongs to.
  int _diagDialFailGeneration = -1;

  /// Drops the suppression state when the diagnostics switch changed since
  /// it was built (see [RpDiag.generation]).
  void _diagSyncDialFailState() {
    if (_diagDialFailGeneration == RpDiag.generation) return;
    _diagDialFailGeneration = RpDiag.generation;
    _diagDialFailClass.clear();
    _diagDialFailSuppressed.clear();
    _diagSilentBackoff.clear();
    _diagSuppressedDials = 0;
  }

  /// Bounded like the peer repository's address set; this only caps it.
  static const int _diagDialFailCapacity = 256;

  /// `dial_failed: SocketException: … errno = 101` → `dial_failed#101`:
  /// the reason without the parts that differ on every attempt (local
  /// port, message text).
  static String _diagFailureClass(String reason) {
    final head = reason.split(':').first.trim();
    final errno = RegExp(r'errno\s*=\s*(\d+)').firstMatch(reason)?.group(1);
    return errno == null ? head : '$head#$errno';
  }

  /// A dial (or a connection that never came up) failed: emits `conn.down`
  /// unless it repeats the address's last reported failure class.
  void _diagDialFailed(
    String address,
    String reason, {
    required int ageMs,
    required String? node,
    bool intentional = false,
  }) {
    if (!RpDiag.enabled) return;
    _diagSyncDialFailState();
    final cls = _diagFailureClass(reason);
    if (!intentional && _diagDialFailClass[address] == cls) {
      _diagDialFailSuppressed.update(address, (n) => n + 1, ifAbsent: () => 1);
      _diagSuppressedDials++;
      _diagSilentBackoff.add(address);
      return;
    }
    if (_diagDialFailClass.length >= _diagDialFailCapacity &&
        !_diagDialFailClass.containsKey(address)) {
      _diagDialFailClass.remove(_diagDialFailClass.keys.first);
    }
    if (!intentional) _diagDialFailClass[address] = cls;
    RpDiag.emit(DiagEvt.connDown, {
      DiagKey.addr: address,
      DiagKey.node: node,
      DiagKey.reason: reason,
      DiagKey.ageMs: ageMs,
      DiagKey.wasUp: false,
      DiagKey.intentional: intentional,
      DiagKey.mailboxHost: _diagIsMailboxHost(address),
      DiagKey.peers: _sendablePeers.length,
      DiagKey.dialFail: _diagDialFailSuppressed.remove(address),
    });
  }

  /// Suppressed failed dials so far (tests).
  @visibleForTesting
  int get diagSuppressedDialsForTesting => _diagSuppressedDials;

  void _diagConnUp(ActivePeer peer, {required bool identityChanged}) {
    if (!RpDiag.enabled) return;
    _diagSyncDialFailState();
    _diagDialFailClass.remove(peer.address);
    RpDiag.emit(DiagEvt.connUp, {
      DiagKey.dialFail: _diagDialFailSuppressed.remove(peer.address),
      DiagKey.addr: peer.address,
      DiagKey.node: peer.discoveredNodeId,
      DiagKey.dialMs: DateTime.now()
          .difference(peer.connectedSince)
          .inMilliseconds,
      DiagKey.mailboxHost: _diagIsMailboxHost(peer.address),
      DiagKey.peers: _sendablePeers.length,
      DiagKey.pinned: peer.protocol24 ? peer.isPinned : null,
      DiagKey.identityChanged: peer.protocol24 ? identityChanged : null,
    });
  }

  void _diagConnDown(ActivePeer peer, {required bool intentional}) {
    if (!RpDiag.enabled) return;
    final upSince = peer.upSince;
    if (upSince == null) {
      _diagDialFailed(
        peer.address,
        peer.disconnectReason ?? 'unknown',
        ageMs: DateTime.now().difference(peer.connectedSince).inMilliseconds,
        node: peer.discoveredNodeId,
        intentional: intentional,
      );
      return;
    }
    RpDiag.emit(DiagEvt.connDown, {
      DiagKey.addr: peer.address,
      DiagKey.node: peer.discoveredNodeId,
      DiagKey.reason: peer.disconnectReason ?? 'unknown',
      DiagKey.ageMs: DateTime.now().difference(upSince).inMilliseconds,
      DiagKey.wasUp: true,
      DiagKey.intentional: intentional,
      DiagKey.mailboxHost: _diagIsMailboxHost(peer.address),
      DiagKey.peers: _sendablePeers.length,
    });
  }

  /// State of the connection to the node at [endpoint] — the conditions an
  /// `oh.unreachable` / `oh.failover` event is judged by (T168).
  Map<String, Object?> _diagHostConditions(String? endpoint) {
    if (endpoint == null) return const {};
    final live = _livePeerFor(endpoint);
    final String state;
    if (live == null) {
      state = 'absent';
    } else if (live.canSendCommands) {
      state = 'connected';
    } else if (live.isDisconnected) {
      state = 'disconnected';
    } else {
      state = 'connecting';
    }
    final next = _nextRetryTime[endpoint];
    final now = _now();
    final hostAddresses = _hostAddresses(endpoint);
    return {
      DiagKey.hostState: state,
      DiagKey.hostRetry: _retryCounts[endpoint] ?? 0,
      DiagKey.hostBackoffMs: next != null && now.isBefore(next)
          ? next.difference(now).inMilliseconds
          : 0,
      DiagKey.hostDialing: _dialsInFlight.contains(endpoint),
      DiagKey.altPeers: _sendablePeers
          .where((p) => !hostAddresses.contains(p.address))
          .length,
    };
  }

  /// Comma-separated node ids of [hops] (diagnostics only).
  static String _diagHopIds(List<GarlicHop> hops) =>
      hops.map((h) => _hexEncode(h.nodeId)).join(',');

  /// Message id → when its first send attempt left, for the latency of
  /// `ack.delivered`. Filled only while diagnostics are on; bounded.
  final LinkedHashMap<String, int> _diagSentAtMs = LinkedHashMap();
  static const int _diagSentAtCapacity = 512;

  void _diagNoteSent(String? messageIdHex) {
    if (messageIdHex == null) return;
    if (_diagSentAtMs.containsKey(messageIdHex)) return;
    while (_diagSentAtMs.length >= _diagSentAtCapacity) {
      _diagSentAtMs.remove(_diagSentAtMs.keys.first);
    }
    _diagSentAtMs[messageIdHex] = DateTime.now().millisecondsSinceEpoch;
  }

  /// One `send.attempt` per garlic packet handed to [submitVia]. Never
  /// throws: diagnostics must not turn a completed send into an error.
  void _diagSendAttempt({
    required String kind,
    required ActivePeer submitVia,
    required List<GarlicHop> hops,
    required List<int> targetOhId,
    required Uint8List packet,
    required String channelId,
    String? messageIdHex,
    String? targetHost,
    int? routeIndex,
    OnionReturnPath? returnPath,
    String? sessionTagHex,
  }) {
    if (!RpDiag.enabled) return;
    try {
      final submitNode = submitVia.discoveredNodeId;
      RpDiag.emit(DiagEvt.sendAttempt, {
        DiagKey.kind: kind,
        DiagKey.msg: messageIdHex,
        DiagKey.channel: channelId,
        DiagKey.target: _hexEncode(targetOhId),
        DiagKey.targetHost: targetHost,
        DiagKey.route: routeIndex,
        DiagKey.hops: _diagHopIds(hops),
        DiagKey.submit: submitVia.address,
        DiagKey.submitNode: submitNode,
        DiagKey.pktHash: RpDiag.hash16(packet),
        DiagKey.ackRequested: returnPath != null,
        DiagKey.ackTag: returnPath == null
            ? null
            : _hexEncode(returnPath.ackSessionTag),
        DiagKey.retHops: returnPath == null
            ? null
            : _diagHopIds(returnPath.path.hops),
        DiagKey.selfHop:
            hops.length == 1 &&
            submitNode != null &&
            _hexEncode(hops.single.nodeId) == submitNode,
        DiagKey.sessionTag: sessionTagHex,
      });
      if (kind != 'channel-ack') _diagNoteSent(messageIdHex);
    } catch (_) {}
  }

  /// Per-minute polling summary (`fetch.summary`): routine polls are
  /// counted here instead of each producing an event.
  final _DiagFetchStats _diagFetchStats = _DiagFetchStats();

  /// Runs at the end of every poll cycle. Emits once a minute when
  /// something happened (failures, items, Notifies, suppressed dials, rate
  /// limit drops), otherwise only as a heartbeat every
  /// [_DiagFetchStats.heartbeatMs] — an idle device must not wake the radio
  /// for an upload every minute. Clock: [_now].
  void _diagMaybeFlushFetchSummary() {
    final nowMs = _now().millisecondsSinceEpoch;
    if (!RpDiag.enabled) {
      _diagFetchStats.reset(nowMs);
      _diagSuppressedDials = 0;
      return;
    }
    final interesting =
        _diagFetchStats.failures > 0 ||
        _diagFetchStats.items > 0 ||
        _diagFetchStats.notifies > 0 ||
        _diagSuppressedDials > 0 ||
        RpDiag.dropped > 0;
    if (!_diagFetchStats.due(nowMs, interesting: interesting)) return;
    RpDiag.emit(DiagEvt.fetchSummary, {
      DiagKey.windowMs: nowMs - _diagFetchStats.sinceMs!,
      DiagKey.dialFail: _diagSuppressedDials,
      DiagKey.polls: _diagFetchStats.polls,
      DiagKey.fetchOk: _diagFetchStats.ok,
      DiagKey.fetchFail: _diagFetchStats.failures,
      DiagKey.items: _diagFetchStats.items,
      DiagKey.notifies: _diagFetchStats.notifies,
      DiagKey.mailboxes: _registeredOHs.length,
      DiagKey.peers: _sendablePeers.length,
      DiagKey.intervalS: _pollInterval.inSeconds,
      DiagKey.diagDropped: RpDiag.takeDropped(),
    });
    _diagFetchStats.reset(nowMs);
    _diagSuppressedDials = 0;
  }

  /// Runs the summary check as the end of a poll cycle would (tests).
  @visibleForTesting
  void diagFlushFetchSummaryForTesting() => _diagMaybeFlushFetchSummary();

  /// Ends every pause in fetching (see [_Unanswered]). The counts stay, so
  /// one more unanswered fetch pauses again.
  void _resumeAllFetches() {
    for (final host in _hostFetches.values) {
      host.resume();
    }
    for (final oh in _registeredOHs) {
      _mailboxFetches[oh]?.resume();
    }
  }

  /// The established connection to [peer] was lost (not dropped by us):
  /// [_resumeAllFetches] for its node and the mailboxes it hosts.
  /// The mailboxes whose pause ends here are fetched once it is back: a
  /// running cycle may have passed them over already.
  void _resumeFetchesOf(ActivePeer peer) {
    final now = _elapsed();
    final host = _hostFetches[_hostKey(peer)];
    final hostPaused = host?.isPaused(now) ?? false;
    host?.resume();
    for (final oh in _hostedBy(peer)) {
      final state = _mailboxFetches[oh];
      if (state != null && (hostPaused || state.isPaused(now))) {
        state.resume();
        state.awaitsHost = true;
      }
    }
  }

  /// Drops a connection that left a fetch or registration unanswered and
  /// redials at once. Answers carry no request id, so an answer still to come
  /// on this connection must not be taken for the one to a later request
  /// (T233); it is also how a half-open connection is noticed early (T33).
  /// What slows down towards a node that stays silent is the asking (see
  /// [_Unanswered]), not the redial: the connection stays usable for sending.
  /// Does nothing if the connection is gone already. Disconnects before its
  /// first await, so nothing more is sent over [peer].
  Future<void> _forceReconnect(ActivePeer peer, String request) async {
    if (_disconnected || peer.isDisconnected) return;
    final address = peer.address;
    RpLog.info(
      'RedPandaLightClient: $request unanswered on $address — dropping the '
      'connection and redialing',
    );
    // Noted now: under which names the node is known shows only while it is
    // connected.
    for (final oh in _registeredOHs) {
      final endpoint = oh.serverEndpoint;
      if (endpoint != null && identical(_livePeerFor(endpoint), peer)) {
        _fetchesOf(oh).redialUntil = _elapsed() + redialGrace;
      }
    }
    // Intentional: the node is not proven bad, the CONNECTION is — do not
    // score a failure against the address.
    _intentionalDisconnects.add(address);
    final gone = peer.disconnect();
    // Redial on this connection check: the disconnect callback has just
    // applied the retry backoff.
    _nextRetryTime.remove(address);
    _retryCounts.remove(address);
    await gone;
    await _runConnectionCheck();
  }

  /// Whether the host of [oh] is being redialed by [_forceReconnect] for no
  /// longer than [redialGrace].
  bool _isRedialing(OHRegistration oh) {
    final until = _mailboxFetches[oh]?.redialUntil;
    return until != null && _elapsed() < until;
  }

  /// Fetches [oh] in a follow-up as soon as its host is connected (again).
  void _fetchWhenHostIsBack(OHRegistration oh) {
    final endpoint = oh.serverEndpoint;
    if (endpoint != null && _livePeerFor(endpoint)?.canSendCommands == true) {
      _fetchSoon(oh);
    } else {
      _fetchesOf(oh).awaitsHost = true;
    }
  }

  /// [peer] is connected: fetches what waited for it, also while a full cycle
  /// runs (the follow-up then runs at its end).
  void _fetchAwaited(ActivePeer peer) {
    for (final oh in _registeredOHs) {
      final endpoint = oh.serverEndpoint;
      if (_mailboxFetches[oh]?.awaitsHost != true || endpoint == null) continue;
      if (!identical(_livePeerFor(endpoint), peer)) continue;
      _fetchesOf(oh).awaitsHost = false;
      _fetchSoon(oh);
    }
  }

  /// A follow-up fetch of [oh], within the poll-start budget.
  void _fetchSoon(OHRegistration oh) {
    if (!_pollingEnabled) return;
    _queueFollowUp(_hexEncode(oh.ohId));
    if (!_pollInProgress) _armPollTimer();
  }

  /// Fetches the mailboxes of [channelId] which rest because its key or group
  /// was missing.
  void _fetchKeyed(String channelId) {
    for (final oh in _registeredOHs) {
      final state = _mailboxFetches[oh];
      if (oh.channelId != channelId || state?.keylessUntil == null) continue;
      state!.keylessUntil = null;
      _fetchSoon(oh);
    }
  }

  /// The mailboxes (hex ids) a follow-up fetch is queued for.
  @visibleForTesting
  Set<String> get queuedFollowUpsForTesting => {..._pollFollowUpOhs};

  void _queueFollowUp(String ohHex) {
    if (_pollFollowUpOhs.isEmpty) {
      _pollFollowUpSinceMicros = _pollClock.elapsedMicroseconds;
    }
    _pollFollowUpOhs.add(ohHex);
  }

  /// Whether one of [endpoints] belongs to a live entry of [_peers] other
  /// than [address] itself.
  bool _isAliasOfConnected(String address, Set<String> endpoints) {
    for (final entry in _peers.entries) {
      if (entry.key == address || entry.value.isDisconnected) continue;
      final known = _resolvedEndpoints[entry.key];
      if (known != null && known.any(endpoints.contains)) return true;
    }
    return false;
  }

  /// The live peer serving [endpoint]: the connection under that exact
  /// address, else one under another name of the same `ip:port` (T154 alias
  /// dedup only ever keeps one of them connected). Falls back to the exact
  /// entry, live or not, so callers keep their previous view of it.
  ActivePeer? _livePeerFor(String endpoint) {
    final exact = _peers[endpoint];
    if (exact != null && !exact.isDisconnected) return exact;
    final wanted = _resolvedEndpoints[endpoint] ?? _literalEndpoint(endpoint);
    if (wanted == null || wanted.isEmpty) return exact;
    for (final entry in _peers.entries) {
      if (entry.value.isDisconnected) continue;
      final known = _resolvedEndpoints[entry.key];
      if (known != null && known.any(wanted.contains)) return entry.value;
    }
    return exact;
  }

  /// [endpoint] plus the address of the live peer serving it under another
  /// name (see [_livePeerFor]) — for excluding an OH's host node by address.
  Set<String> _hostAddresses(String? endpoint) => {
    ?endpoint,
    if (endpoint != null) ?_livePeerFor(endpoint)?.address,
  };

  /// Node identity of the live peer serving [endpoint] (under any of its
  /// names), for excluding an OH's host node from its own garlic routes even
  /// when the peer list knows it under a different address.
  String? _hostNodeId(String? endpoint) =>
      endpoint == null ? null : _livePeerFor(endpoint)?.discoveredNodeId;

  /// The nodes hosting an own mailbox, which relay only if too few others do
  /// (see [HopSelector.softExclude]).
  ({Set<String> addresses, Set<String> nodeIds}) _ownMailboxHosts() => (
    addresses: {
      for (final oh in _registeredOHs) ..._hostAddresses(oh.serverEndpoint),
    },
    nodeIds: {for (final oh in _registeredOHs) ?_hostNodeId(oh.serverEndpoint)},
  );

  /// T162: the node hosting our own mailbox [ownOh] as the closing hop of a
  /// path that ends in that mailbox (our RGBs and R-ACK return paths).
  ///
  /// Without it the last relay receives a deliver for an OH it does not host
  /// and has to resolve the host through the DHT (MS02b `OhForwarder`). On
  /// the testnet nodes that lookup is rejected whenever the same node looked
  /// the same OH up in the last 30 s (the anti-loop blacklist of
  /// `KademliaSearchJob`) — and a reply plus the R-ACK of the message it
  /// answers hit the same OH within milliseconds, so replies were dropped
  /// with HANDLE_EXPIRED after a 15 s parked retry. With the host closing the
  /// path the deliver is deposited locally; no node resolves anything. The
  /// last relay no longer learns the oh_id either (only the host, which
  /// knows it anyway, decrypts the deliver layer).
  ///
  /// The host's identity (node id AND X25519 key) is taken only from our
  /// own handshake with the live connection serving the OH endpoint — never
  /// from the peer repository, whose entries any node can overwrite with
  /// its peer lists (T162 review F1: a stale or planted pair would make the
  /// host unable to decrypt — or a third node able to drop — every reply
  /// and every R-ACK). Null without such a connection; the path then ends at
  /// the last relay as before (pre-T162 shape).
  OnionPath? _ownHostHop(
    OHRegistration ownOh, {
    OnionPath along = OnionPath.empty,
  }) => _hostHop(ownOh.serverEndpoint, along: along);

  /// The node behind [endpoint] as a garlic hop, known from our own live
  /// connection to it (see [_ownHostHop]); null without one.
  OnionPath? _hostHop(String? endpoint, {OnionPath along = OnionPath.empty}) {
    if (endpoint == null) return null;
    // Only a connection that is still up (review G3): _livePeerFor may hand
    // back a disconnected entry until the next connection check removes it.
    final live = _livePeerFor(endpoint);
    return live == null || live.isDisconnected
        ? null
        : _selfHop(live, along: along);
  }

  /// T162: [relays] closed by the host of [ownOh] (see [_ownHostHop]).
  ///
  /// Without relays the path stays empty: a 0-hop return path makes the
  /// depositing node the final station (local deposit, MS02b otherwise),
  /// while `[host]` would make it build an onion whose first hop may be
  /// itself — in a single-node network (T45 self-hop) the depositing node IS
  /// the host and has no route to itself, so the R-ACK was dropped. A relay
  /// that is the host under another address is removed rather than letting
  /// the host forward to itself.
  OnionPath _closeAtOwnHost(OnionPath relays, OHRegistration ownOh) {
    if (relays.isEmpty) return relays;
    final host = _ownHostHop(ownOh, along: relays);
    if (host == null) return relays;
    final hostHex = _hexEncode(host.hops.single.nodeId);
    final onlyRelays = relays.withHops([
      for (final hop in relays.hops)
        if (_hexEncode(hop.nodeId) != hostHex) hop,
    ]);
    return onlyRelays.isEmpty ? onlyRelays : onlyRelays.followedBy(host);
  }

  /// T239: the return [path] of a request, arranged so that the node that
  /// sends the answer is not its first hop. [exit] is the last forward hop
  /// (node id, hex), which executes a record lookup; a deliver is answered
  /// by the host of its target mailbox, [depositor] (null if unknown), or
  /// by [exit] if that one cannot deposit or forward it. First choice is a
  /// first hop that is neither, then one that is not the answering host.
  /// Without any the path is empty and the node delivers the answer itself.
  OnionPath _startingElsewhere(
    OnionPath path,
    OHRegistration ownOh, {
    required String exit,
    required String? depositor,
  }) {
    if (path.isEmpty) return path;
    final host = _ownHostHop(ownOh);
    final hops = path.hops;
    final closed =
        host != null &&
        _hexEncode(hops.last.nodeId) == _hexEncode(host.hops.single.nodeId);
    final relays = closed ? hops.sublist(0, hops.length - 1) : hops;
    for (final avoid in [
      {exit, ?depositor},
      {depositor ?? exit},
    ]) {
      bool free(GarlicHop hop) => !avoid.contains(_hexEncode(hop.nodeId));
      final first = relays.indexWhere(free);
      if (first >= 0) {
        return path.withHops([
          relays[first],
          for (var i = 0; i < hops.length; i++)
            if (i != first) hops[i],
        ]);
      }
      // The closing host alone, if it is known not to be the answering node.
      if (closed && depositor != null && free(hops.last)) {
        return path.withHops([hops.last]);
      }
    }
    return path.withHops(const []);
  }

  /// T234: [path] to a mailbox of an earlier app version, ending at
  /// the host behind [endpoint] itself, which deposits locally — the host
  /// takes the place of the last relay, so the hop count and with it the size
  /// budget stay. Null without a live connection of our own to the host; one
  /// is requested then, if [endpoint] is in the own peer directory, and the
  /// caller takes the ordinary route this time. An address only a member or
  /// partner named is never dialled.
  OnionPath? _endAtHost(OnionPath path, String? endpoint) {
    if (endpoint == null) return null;
    final host = _hostHop(endpoint, along: path);
    if (host == null) {
      if (_peerRepository.knownAddresses.contains(endpoint)) {
        unawaited(addPeer(endpoint));
      }
      return null;
    }
    final hostHex = _hexEncode(host.hops.single.nodeId);
    final relays = [
      for (final hop in path.hops)
        if (_hexEncode(hop.nodeId) != hostHex) hop,
    ];
    if (relays.length == path.length && relays.isNotEmpty) relays.removeLast();
    return path.withHops(relays).followedBy(host);
  }

  /// The own mailbox of [channelId] that paths and requests use: a derived
  /// one if there is one, else one of an earlier app version. [copy] picks
  /// among several, in turn.
  OHRegistration? _ownOhFor(
    String channelId, {
    bool needsEndpoint = false,
    int copy = 0,
  }) {
    final own = [
      for (final oh in _registeredOHs)
        if (oh.channelId == channelId &&
            (!needsEndpoint || oh.serverEndpoint != null))
          oh,
    ];
    final derived = own.where((oh) => oh.isDerived).toList();
    final usable = derived.isEmpty ? own : derived;
    return usable.isEmpty ? null : usable[copy % usable.length];
  }

  /// T162: the hops of a path that the [NodeScorer] should learn from — the
  /// relays, without a closing mailbox host. The closing host is never a
  /// relay choice (it is fixed by where the OH lives), so crediting or
  /// blaming it would only skew its score as a relay in OTHER channels.
  /// [closingHostHex] is our own host for our return paths; a partner's RGB
  /// longer than [defaultHopCount] ends at the partner's host.
  Iterable<String> _scoredHopIds(
    List<GarlicHop> hops, {
    String? closingHostHex,
  }) sync* {
    for (var i = 0; i < hops.length; i++) {
      final hex = _hexEncode(hops[i].nodeId);
      final isLast = i == hops.length - 1;
      if (isLast && (hex == closingHostHex || hops.length > defaultHopCount)) {
        continue;
      }
      yield hex;
    }
  }

  /// T162 route diagnostics (debug level only, i.e. only in a lab/test client
  /// log): `address/nodeId-prefix` of a garlic hop as the peer list knows it.
  String _diagHop(List<int> nodeId) {
    final hex = _hexEncode(nodeId);
    for (final address in _peerRepository.knownAddresses) {
      if (_knownNodeId(address) == hex) {
        return '$address/${hex.substring(0, 8)}';
      }
    }
    return '?/${hex.substring(0, 8)}';
  }

  /// T162: `a > b > c` for a hop list, see [_diagHop].
  String _diagRoute(List<GarlicHop> hops) =>
      hops.isEmpty ? '(none)' : hops.map((h) => _diagHop(h.nodeId)).join(' > ');

  /// T162: one debug line per garlic send naming every station, the target
  /// mailbox and the return path of the requested R-ACK. Built only when
  /// debug logging is on (hop ids and OH ids are privacy-sensitive).
  void _diagSend(
    String kind, {
    required String channelId,
    required List<GarlicHop> hops,
    required List<int> ohId,
    String? messageIdHex,
    OnionReturnPath? returnPath,
  }) {
    if (RpLog.minLevel != LogLevel.debug) return;
    // Diagnostics must never turn a completed send into an error (the RGB
    // would then be reused): build the line defensively.
    try {
      _diagSendLine(kind, channelId, hops, ohId, messageIdHex, returnPath);
    } catch (_) {}
  }

  void _diagSendLine(
    String kind,
    String channelId,
    List<GarlicHop> hops,
    List<int> ohId,
    String? messageIdHex,
    OnionReturnPath? returnPath,
  ) {
    final rp = returnPath == null
        ? 'none'
        : 'ackOh=${_hexEncode(returnPath.ackOhId).substring(0, 8)} '
              'via ${_diagRoute(returnPath.path.hops)}';
    RpLog.debug(
      'RedPandaLightClient: T162 route $kind msg=${messageIdHex ?? '-'} '
      'channel=${channelId.substring(0, 8)} '
      'oh=${_hexEncode(ohId).substring(0, 8)} '
      'hops=${_diagRoute(hops)} exit=${hops.isEmpty ? '-' : _diagHop(hops.last.nodeId)} '
      'returnPath=$rp',
    );
  }

  /// `{ip:port}` for an IP-literal [address], null for a host name or a
  /// malformed address.
  static Set<String>? _literalEndpoint(String address) {
    final parts = address.split(':');
    if (parts.length != 2) return null;
    final literal = InternetAddress.tryParse(parts[0]);
    return literal == null ? null : {'${literal.address}:${parts[1]}'};
  }

  static bool _isIpLiteralAddress(String address) =>
      InternetAddress.tryParse(address.split(':').first) != null;

  /// The `ip:port` endpoints [address] (`host:port`) resolves to. IP literals
  /// skip DNS (TD260). A failed or timed-out lookup yields an empty set: the
  /// address is then not recognised as an alias and simply dialled, where
  /// the same failure ends in the regular backoff.
  Future<Set<String>> _resolveEndpoint(String address) async {
    final literal = _literalEndpoint(address);
    if (literal != null) return literal;
    final parts = address.split(':');
    if (parts.length != 2) return const {};
    final host = parts[0];
    final port = parts[1];
    try {
      final lookup = await _lookup(host).timeout(lookupTimeout);
      return {for (final addr in lookup) '${addr.address}:$port'};
    } catch (e) {
      RpLog.debug('RedPandaLightClient: Lookup of $host failed: $e');
      return const {};
    }
  }

  @override
  Future<void> addPeer(String address) async {
    _peerRepository.updatePeer(address);
    _runConnectionCheck();
  }

  /// Terminal full shutdown (see [connect] for the single-use contract):
  /// stops all timers, disconnects every peer, clears all in-memory state and
  /// permanently closes every broadcast stream controller. The instance is
  /// dead afterwards — a subsequent [connect] throws [StateError]. Idempotent:
  /// closing already-closed controllers is a no-op.
  @override
  Future<void> disconnect() async {
    if (_disconnected) return; // idempotent: the teardown runs exactly once
    _disconnected = true;
    _batches.close();
    _connectionTimer?.cancel();
    _policyChanges?.cancel();
    _renewal?.close();
    _hopBundles?.close();
    _failedDials.clear();
    _cryptoState?.close();
    _pollingEnabled = false; // stop the self-rescheduling poll loop (T27)
    _nextPollAt = null;
    _pollFollowUpOhs.clear();
    _missedNotifyAt.clear();
    _pollingTimer?.cancel();
    _pollingTimer = null;
    _renewalTimer?.cancel();
    _renewalTimer = null;
    // Copy: a connection check suspended in a DNS lookup may still insert
    // into _peers while we await here.
    for (final peer in List.of(_peers.values)) {
      await peer.disconnect();
    }
    _peers.clear();
    _dialsInFlight.clear();
    _resolvedEndpoints.clear();
    _registeredOHs.clear();
    _inactiveOHs.clear();
    _hostFetches.clear();
    _expiredTargets.clear();
    _ratchetSessions.clear();
    _pendingRgbs.clear();
    _restoredChannels.clear();
    _contactLost.clear();
    _searching.clear();
    _searchQueue.clear();
    for (final timer in _searchPlaceTimers.values) {
      timer.cancel();
    }
    _searchPlaceTimers.clear();
    _announcedAfterSwitch.clear();
    _fetchFailureCounts.clear();
    _failoversInProgress.clear();
    _failoversPutOff.clear();
    _pendingOhUpdates.clear();
    for (final timer in _pairingLookupTimers.values) {
      timer.cancel();
    }
    _pairingLookupTimers.clear();
    for (final timer in _yesterdayLookupTimers.values) {
      timer.cancel();
    }
    _yesterdayLookupTimers.clear();
    for (final hold in _prePublishHolds.values) {
      hold.release(); // release a held publish (it sees _disconnected)
    }
    // One channel to close — the old per-event controllers for ACKs, node
    // scores and group state were never closed at all.
    await _stateController.close();
    _updateStatus(ConnectionStatus.disconnected);
  }

  // --- OH Registration & Message state ---
  final List<OHRegistration> _registeredOHs = [];

  /// Restored mailboxes of the other protocol: not fetched, subscribed,
  /// renewed or handed out, only kept until they expire.
  final List<OHRegistration> _inactiveOHs = [];

  /// An earlier app version's mailbox is one of protocol 23.
  bool _isOtherProtocol(OHRegistration oh) =>
      oh.isOtherProtocol(protocol24: protocol24);

  /// The single outbound state channel (see [StateUpdate]): every one-way
  /// state change — ratchet, garlic session, OH mailbox/fetch/own-set/
  /// peer-set, ACKs, node scores, group state — is published here and
  /// nowhere else.
  final _stateController = StreamController<StateUpdate>.broadcast();

  /// Publishes one state change. The only emit path — the closed-check
  /// lives here instead of at ~20 call sites.
  void _emitState(StateUpdate update) => _batches.add(update);

  late final _batches = ReceivedBatches((update) {
    if (!_stateController.isClosed) _stateController.add(update);
  });

  /// Set by the network worker: the app behind it answers every
  /// [ReceivedBatch] with [confirmReceived].
  set awaitsStored(bool value) => _batches.enabled = value;

  @override
  void confirmReceived(
    String batchId, {
    bool stored = true,
    Set<String> notStored = const {},
  }) => _batches.answer(batchId, stored: stored, notStored: notStored);

  // --- OH failover state (T21) ---

  /// Consecutive host-unreachable fetch failures per OH (hex id). Counted
  /// only while an ALTERNATIVE node is connected — total network loss (e.g.
  /// airplane mode) must never look like a dead host node.
  final Map<String, int> _fetchFailureCounts = {};

  /// After this many consecutive host-unreachable fetch cycles the channel
  /// fails over to a reachable node. With the idle cadence (30 s) that is
  /// ~1.5 min of a provably one-sided outage.
  static const int failoverFetchFailureThreshold = 3;

  /// Channels with a failover currently running (guards re-entry — the old
  /// handle keeps failing while the new one registers).
  final Set<String> _failoversInProgress = {};

  /// Completes when the last queued failover is through registering: they run
  /// one after the other, so each knows which nodes did not answer.
  Future<void> _failoverTurn = Future.value();

  /// Pending in-band `oh_update` announcements per channel: the descriptor
  /// of the NEW own mailbox still to be told to the partner. Re-sent (same
  /// message id — the partner deduplicates) on the next poll cycles until
  /// [_PendingOhUpdate.remainingSends] runs out; a lost announce would leave
  /// the partner depositing into the dead mailbox forever.
  final Map<String, _PendingOhUpdate> _pendingOhUpdates = {};
  Timer? _pollingTimer;
  Timer? _renewalTimer;

  // Guards against overlapping timer ticks, so one cycle at a time walks
  // the mailboxes and tracks [_cycleFetchPhase]. The fetches themselves are
  // serialized by [fetchMessages] (T212).
  bool _pollInProgress = false;
  bool _renewalInProgress = false;

  /// T167: per-OH fetch progress of the running poll cycle (OH hex → phase).
  /// Filled when a cycle starts, cleared when it ends; tells [_handleNotify]
  /// whether the running cycle will still pick up the notified mail.
  final Map<String, _CycleFetchPhase> _cycleFetchPhase = {};

  /// T167 diagnostics: OH hex → when a Notify arrived that the running cycle
  /// had already fetched past; the next fetch of that OH logs the wait.
  final Map<String, DateTime> _missedNotifyAt = {};

  /// Mailbox poll cadence while no conversation is active. Kept at 30 s so
  /// idle traffic/metadata stays as before (T27).
  static const Duration idlePollInterval = Duration(seconds: 30);

  /// Faster poll cadence while a conversation is active (T27): the fixed
  /// 30 s tick dominated delivery latency (emulator duo E2E S2 p95 ~28 s —
  /// latency is simply the distance from a send to the receiver's next
  /// tick). 5 s bounds active-chat latency at ~6 s without touching the
  /// idle cadence. Node-side rate limiting only applies to OH registration
  /// (5/min per connection), not to fetches.
  static const Duration activePollInterval = Duration(seconds: 5);

  /// How long after the last chat activity (own send, non-empty fetch,
  /// fresh OH registration) the fast cadence is kept before falling back
  /// to [idlePollInterval].
  static const Duration pollActivityWindow = Duration(seconds: 60);

  /// Minimum pause between two poll cycles. Cycles are scheduled at a
  /// fixed rate (the last cycle's duration is subtracted from the next
  /// delay): a cycle involves multiple signed round-trips and decryptions,
  /// which on slow devices/debug builds can take several seconds —
  /// fixed-delay scheduling would silently stretch the effective cadence
  /// by that amount (T27: it pushed the active cadence from 5 s to ~12 s
  /// in the emulator harness).
  static const Duration minPollGap = Duration(seconds: 1);

  /// Whether the self-rescheduling poll loop is running (between
  /// [_startPolling] and [disconnect]).
  bool _pollingEnabled = false;

  /// Timestamp of the last chat activity; drives [_pollInterval].
  DateTime _lastChatActivity = DateTime.fromMillisecondsSinceEpoch(0);

  /// When the next regular (full) poll cycle is due — lets fresh activity
  /// pull an already-scheduled (slow) poll forward. Follow-up fetches (T167)
  /// run in between without moving it, so a stream of Notifies cannot starve
  /// the maintenance work of the full cycle.
  DateTime? _nextPollAt;

  /// T167: OHs (hex) notified after the running cycle had already fetched
  /// past them. Fetched by a follow-up right after the cycle, or first by
  /// the next full cycle, whichever runs first.
  final Set<String> _pollFollowUpOhs = {};

  /// T167: how many poll cycles (full or follow-up) may start back to back
  /// before the start rate is capped — see [_pollStartDelay].
  static const int pollBurst = 5;

  /// T167: once [pollBurst] is spent, one cycle start per this period.
  /// Shorter than [minPollGap] on purpose: [minPollGap] spaces the *full*
  /// cycles (many signed round trips, decryptions, maintenance) of the
  /// fixed-rate loop, while the starts this bucket mostly paces are
  /// follow-ups — one signed fetch per notified mailbox, driven by real mail.
  /// A conversation produces about three Notifies per message (the partner
  /// deposits into every one of our [ohRedundancy] mailboxes); at one start
  /// per [minPollGap] the lab saw follow-ups queue up for ~0.9 s.
  static const Duration pollStartRefill = Duration(milliseconds: 500);

  /// T167: an idle Notify waits this long before its follow-up starts, so
  /// the redundant copies' Notifies (lab: within 15–40 ms) share one start.
  static const Duration notifyCoalesceDelay = Duration(milliseconds: 25);

  /// T167: poll-start budget, a token bucket kept as time credit: each cycle
  /// start costs [pollStartRefill], the credit grows with wall time and is
  /// capped at [pollBurst] × [pollStartRefill]. Credit as of
  /// [_pollCreditAtMicros] on [_pollClock].
  int _pollCreditMicros = pollBurst * pollStartRefill.inMicroseconds;
  int? _pollCreditAtMicros;

  /// T167: monotonic clock for the poll-start budget and the coalesce window.
  /// `DateTime.now()` can step backwards (NTP, a user changing the time); a
  /// wall-clock credit would then go negative by the jump and hold back every
  /// cycle for that long.
  final Stopwatch _pollClock = Stopwatch()..start();

  /// T167: when [_pollFollowUpOhs] last went from empty to non-empty.
  int _pollFollowUpSinceMicros = 0;

  /// Whether the running cycle (if any) is a full one. A full cycle sets
  /// [_nextPollAt] itself when it ends; a follow-up keeps it, so a pull
  /// forward requested during a follow-up must still be applied.
  bool _fullCycleInProgress = false;

  /// Serializes fire-and-forget batch acks (T27): one in flight at a time.
  Future<void> _ackFetchTail = Future.value();

  /// OHs are renewed when they expire within this window.
  static const Duration renewalThreshold = Duration(days: 1);

  /// Interval for the renewal check timer.
  static const Duration renewalCheckInterval = Duration(minutes: 5);

  /// The responses each connection still owes us: RegisterOhResponse (151),
  /// SubscribeResponse (160), FetchResponse (153) and AckFetchResponse (157)
  /// carry no request id. A node answers in request order on one connection,
  /// so they are matched FIFO per connection; nothing orders two connections.
  /// The queues go with their connection.
  final Map<ActivePeer, _PeerResponses> _responses = {};

  _PeerResponses _responsesOf(ActivePeer peer) => peer.isDisconnected
      ? (_PeerResponses(_elapsed)..close())
      : _responses[peer] ??= _PeerResponses(_elapsed);

  /// Serializes subscribes (T38): chains every subscribe so only one
  /// SubscribeRequest is in flight at a time.
  Future<void> _subscribeTail = Future.value();

  /// Enqueues a serialized subscribe of [oh] (see [_subscribeTail]).
  void _enqueueSubscribe(OHRegistration oh) {
    _subscribeTail = _subscribeTail.then((_) => _subscribe(oh)).catchError((
      Object e,
    ) {
      RpLog.info('RedPandaLightClient: subscribe error: $e');
    });
  }

  void _handleCommandResponse(ActivePeer peer, int command, List<int> payload) {
    if (command == _cmdOutboundRegisterOhRes) {
      _responses[peer]?.registers.handle(payload);
      return;
    }
    if (command == _cmdOutboundSubscribeRes) {
      // Connection-Notify (T38): SubscribeResponse, FIFO-matched.
      _responses[peer]?.subscribes.handle(payload);
      return;
    }
    if (command == _cmdOutboundNotify) {
      // Connection-Notify (T38): unsolicited Notify — new mail for an OH.
      // The node has something to say: ask it again (T233). The entry stays:
      // mailboxes left unanswered twice before would not start a new one.
      _hostFetches[_hostKey(peer)]?.answered();
      _handleNotify(payload);
      return;
    }
    if (command == _cmdOutboundFetchRes) {
      _responses[peer]?.fetches.handle(payload);
      return;
    }
    if (command == _cmdOutboundAckFetchRes) {
      _responses[peer]?.acks.handle(payload);
    }
  }

  /// Handles an unsolicited Notify (command 161, T38): the node signals that
  /// a subscribed mailbox received new mail. Pulls the mailbox poll forward
  /// instead of firing a standalone fetch, so the cycle keeps track of which
  /// mailboxes it has fetched (fetches themselves are serialized by
  /// [fetchMessages], T212). A Notify for an
  /// unknown OH is ignored (only logged). The regular poll loop stays as the
  /// fallback for missed Notifies.
  ///
  /// T167: a Notify that lands while a cycle runs is only covered by that
  /// cycle if the cycle has not fetched the OH yet. Otherwise — and whenever
  /// no cycle runs — the OH is queued for a fetch-only follow-up that runs at
  /// once or as soon as the running cycle ends (bounded by
  /// [_pollStartDelay]) instead of waiting out the interval. (Before T167 an
  /// idle Notify pulled the whole cycle forward, with no pause at all.)
  void _handleNotify(List<int> payload) {
    final Notify notify;
    try {
      notify = Notify.fromBuffer(payload);
    } catch (e) {
      RpLog.info('RedPandaLightClient: dropping malformed Notify: $e');
      return;
    }
    final named = _registeredOHs
        .where((oh) => _sameBytes(oh.ohId, notify.ohId))
        .firstOrNull;
    if (named == null) {
      RpLog.info(
        'RedPandaLightClient: Notify for unknown OH '
        '${_hexEncode(notify.ohId)} — ignoring',
      );
      return;
    }
    RpLog.debug(
      'RedPandaLightClient: Notify for OH ${_hexEncode(notify.ohId)} — '
      'pulling mailbox poll forward',
    );
    if (RpDiag.enabled) _diagFetchStats.notifies++;
    _mailboxFetches[named]?.resume();
    // Keep the fast cadence going: a Notify means the conversation is live.
    _lastChatActivity = DateTime.now();
    // T167 diagnostics: where in the poll schedule did this Notify land?
    final ohHex = _hexEncode(notify.ohId);
    final timing = _notifyTimingLabel(ohHex);
    RpLog.debug('RedPandaLightClient: Notify timing $timing');
    if (timing != 'idle' && timing != 'before-fetch') {
      _missedNotifyAt.putIfAbsent(ohHex, DateTime.now);
    }
    if (!_pollingEnabled) return;
    // The running cycle still fetches this OH: nothing to do.
    if (timing == 'before-fetch') return;
    // Already fetched (or in flight, or not in the cycle's snapshot), or no
    // cycle running: fetch this OH in a follow-up — at once when idle, right
    // after the running cycle otherwise (that cycle's end arms the timer).
    // The full cycle keeps its own cadence either way, so a stream of
    // Notifies cannot drive its maintenance work (oh_update resends,
    // republish, redundancy sweep) faster than [activePollInterval].
    _queueFollowUp(ohHex);
    // The follow-up does not move the full cycle, so pull a slow (idle
    // cadence) full cycle forward explicitly. The old idle path did this
    // implicitly: it ran a full cycle, which rescheduled itself at
    // [activePollInterval]. A conversation that just went live must get its
    // maintenance (oh_update resends, ACK expiry) on the fast cadence.
    _notePollActivity();
    if (!_pollInProgress) _armPollTimer();
  }

  /// T167: how far the running poll cycle has got with [ohHex] — `idle` (no
  /// cycle running), `before-fetch` (this cycle still fetches it),
  /// `during-fetch` (request out, response pending — the new item may or may
  /// not be in it), `after-fetch` (already fetched: this cycle will not see
  /// the new item), `not-in-cycle` (registered after the cycle took its
  /// snapshot).
  String _notifyTimingLabel(String ohHex) {
    if (!_pollInProgress) return 'idle';
    switch (_cycleFetchPhase[ohHex]) {
      case null:
        return 'not-in-cycle';
      case _CycleFetchPhase.pending:
        return 'before-fetch';
      case _CycleFetchPhase.inFlight:
        return 'during-fetch';
      case _CycleFetchPhase.done:
        return 'after-fetch';
    }
  }

  /// Subscribes [oh] for real-time Notify (Connection-Notify, T38). The
  /// SubscribeRequest proves ownership exactly like a fetch (Ed25519 over
  /// [CMD_BYTE(159) | oh_id | timestamp_ms(8 BE) | nonce], 0x02 prefix added
  /// by [OHKeypair.sign]) and must reach the handle's host node. Any failure
  /// (host not connected, timeout, non-OK) is tolerated — polling stays the
  /// fallback. A NOT_FOUND means the host forgot the handle, so the same
  /// recovery as a NOT_FOUND fetch is triggered.
  Future<void> _subscribe(OHRegistration oh) async {
    if (_givenUp[oh] == true) return;
    var result = 'error';
    try {
      await _subscribeOnce(oh, (r) => result = r);
    } finally {
      _diagOhEvent(DiagEvt.ohSubscribe, oh, result);
    }
  }

  Future<void> _subscribeOnce(
    OHRegistration oh,
    void Function(String result) diagResult,
  ) async {
    final activePeer = _mailboxPeer(oh, 'subscribe()');
    if (activePeer == null) {
      // _peerForHandle already logged/kicked off the host connection.
      diagResult('host_not_connected');
      return;
    }

    final random = Random.secure();
    final nonce = Uint8List.fromList(
      List<int>.generate(16, (_) => random.nextInt(256)),
    );
    final host = activePeer.identity;
    final request = await _mailboxRequests.subscribe(
      oh,
      DateTime.now(),
      nonce,
      host: host,
    );

    // Given up while signing: not to be subscribed.
    if (_givenUp[oh] == true) {
      diagResult('obsolete');
      return;
    }
    if (!_stillSendable(activePeer, host)) {
      diagResult('host_not_connected');
      return;
    }

    final responses = _responsesOf(activePeer).subscribes;
    final completer = responses.register();
    activePeer.sendCommand(
      _cmdOutboundSubscribeReq,
      Uint8List.fromList(request.writeToBuffer()),
    );

    final List<int> responseBytes;
    try {
      responseBytes = await completer.future.timeout(
        const Duration(seconds: 10),
      );
    } on TimeoutException {
      responses.abandon(completer);
      RpLog.info(
        'RedPandaLightClient: subscribe() no response within 10s — '
        'polling remains the fallback',
      );
      diagResult('no_response');
      return;
    }

    final SubscribeResponse response;
    try {
      response = SubscribeResponse.fromBuffer(responseBytes);
    } catch (e) {
      RpLog.info(
        'RedPandaLightClient: dropping malformed SubscribeResponse: $e',
      );
      diagResult('malformed');
      return;
    }
    diagResult(
      response.status == Status.OK ? 'ok' : 'status ${response.status}',
    );
    if (response.status == Status.OK) {
      RpLog.debug(
        'RedPandaLightClient: subscribed OH ${_hexEncode(oh.ohId)} for Notify',
      );
      return;
    }
    if (response.status == Status.NOT_FOUND) {
      RpLog.info(
        'RedPandaLightClient: subscribe() NOT_FOUND for OH '
        '${_hexEncode(oh.ohId)} — re-registering lost handle',
      );
      unawaited(reregisterLostHandle(oh));
      return;
    }
    RpLog.info(
      'RedPandaLightClient: subscribe() non-OK status: ${response.status}',
    );
  }

  /// (Re-)subscribes every registered OH for real-time Notify (T38). Used on
  /// the connect edge: a subscription lives only for its connection, so a
  /// reconnect must renew it.
  void _subscribeAllHandles() {
    for (final oh in List.of(_registeredOHs)) {
      _enqueueSubscribe(oh);
    }
  }

  /// Outstanding loopback self-tests (T20), keyed by message id (hex). The
  /// fetch pipeline completes and removes the entry when the test message
  /// comes back. Entries of timed-out tests stay registered so a late
  /// arrival is still swallowed instead of surfacing as a chat message;
  /// [_maxPendingLoopbacks] bounds the map (tests are manual one-shots, so
  /// evicting the oldest stale entry is safe).
  final Map<String, Completer<void>> _pendingLoopbacks = {};

  /// Upper bound for [_pendingLoopbacks] (insertion-ordered eviction).
  static const int _maxPendingLoopbacks = 16;

  /// Payload of every T20 loopback self-test message. Receive never matches
  /// on it: the self-test is recognised by its pending message id alone, and
  /// a v4 chat message with this text is an ordinary chat message.
  static const String _loopbackContent = 'loopback self-test';

  /// Channel encryption keys indexed by channel ID.
  /// Populated externally or via addChannelKeys().
  final Map<String, List<int>> _channelEncryptionKeys = {};

  /// The PRIMARY counterpart OH id per channel (== [_channelCounterpartOhSet].first). Kept
  /// as a plain map so the single-target senders (garlic, RGB reply,
  /// direct-deposit fallback, ack routing) stay unchanged — they always aim
  /// at the primary. The multi-deposit fan-out (T42) uses the full set below.
  final Map<String, List<int>> _channelCounterpartOhIds = {};

  /// host:port of the node hosting the counterpart's PRIMARY OH (from the
  /// OHDescriptor), excluded from garlic hop candidates (MS04: no hop ==
  /// destination node).
  final Map<String, String> _channelCounterpartOhEndpoints = {};

  /// The live encryption key of [channelId] (read-only view, for tests and
  /// diagnostics).
  List<int>? channelEncryptionKeyOf(String channelId) {
    final key = _channelEncryptionKeys[channelId];
    return key == null ? null : List.unmodifiable(key);
  }

  /// The display name currently advertised for [channelId] in its rendezvous
  /// record (read-only view, for tests and diagnostics).
  String? rendezvousOwnNameOf(String channelId) =>
      _rendezvous.ownNameOf(channelId);

  /// TD117: restores a channel's rendezvous merge state after a worker
  /// respawn (driven by `CmdRestoreRendezvousState`, whose payload came from
  /// [rendezvousMergeStateOf] before the old worker died). Newest-wins, so it
  /// can only add knowledge.
  void restoreRendezvousMergeState(String channelId, String mergeStateJson) =>
      _rendezvous.restoreMergeState(channelId, mergeStateJson);

  /// The serialized rendezvous merge state of [channelId] (for the worker
  /// -restore projection and for tests), or null when there is nothing known.
  String? rendezvousMergeStateOf(String channelId) =>
      _rendezvous.exportMergeState(channelId);

  /// Refreshes the rendezvous own-OH projection of [channelId] from the live
  /// handle set and reports whether it changed.
  ///
  /// The own-OH list inside [RendezvousManager] is a PROJECTION of
  /// [registeredOutboundHandles], and only the two publish triggers
  /// (a fresh registration, an own-OH set change) ever fed it. A respawned
  /// worker — and an app restart, which is the same thing one level up — gets
  /// its mailboxes back through [restoreOutboundHandle], which is
  /// deliberately not a publish trigger, so the projection stayed EMPTY:
  /// `buildSignedStore` then returns null and the republish sweep silently
  /// published nothing until the next mailbox change (Copilot HIGH on #123).
  /// That would have left the restored merge state (TD117) unpublishable —
  /// the record would keep expiring with the counterpart in it.
  ///
  /// Called by the republish sweep, so the projection is re-derived wherever
  /// the record is about to be refreshed instead of depending on who set it.
  bool refreshRendezvousOwnOhs(String channelId) =>
      _rendezvous.setOwnOhs(channelId, _ownDescriptorsFor(channelId));

  /// The partner's currently known mailbox ids for [channelId], primary
  /// first (read-only view, for tests and diagnostics — mirrors
  /// [registeredOutboundHandles] for the own side).
  ///
  /// T143 (TD153): named with the `Oh` morpheme used by the
  /// `counterpartOh*` parameters of [addChannelKeys] and the
  /// `_channelCounterpartOh*` state; these two accessors were the last
  /// `counterpartMailbox*` spellings for the same concept.
  List<List<int>> counterpartOhIds(String channelId) => [
    for (final oh
        in _channelCounterpartOhSet[channelId] ?? const <_CounterpartOh>[])
      List.unmodifiable(oh.ohId),
  ];

  /// host:port of the node hosting the partner's PRIMARY mailbox, if known
  /// (read-only view, for tests and diagnostics).
  String? counterpartOhEndpoint(String channelId) =>
      _channelCounterpartOhEndpoints[channelId];

  /// T42: the FULL set of the partner's known OH mailboxes per channel.
  /// A send deposits into EVERY entry in parallel (the receiver deduplicates
  /// by message_id), so one dead OH-host node no longer stalls delivery — the
  /// copy on the surviving node arrives without waiting for a failover. The
  /// set is seeded from the QR/primary OH and grown/replaced by the in-band
  /// `oh_update` announce (a JSON array of descriptors, T42). The first entry
  /// mirrors [_channelCounterpartOhIds]/[_channelCounterpartOhEndpoints].
  final Map<String, List<_CounterpartOh>> _channelCounterpartOhSet = {};

  /// Sets the primary counterpart OH (id + endpoint) for [channelId] and seeds the
  /// counterpart OH set with it when no richer set is known yet.
  ///
  /// Only ever called while the channel has NO live counterpart mailbox at all (see
  /// [addChannelKeys]): a set grown via `oh_update` or the T44 rendezvous
  /// lookup is always at least as fresh as anything the app layer persisted,
  /// so a re-registration must not re-point the primary at it.
  void _seedPrimaryCounterpartOh(
    String channelId,
    List<int> ohId,
    String? endpoint,
  ) {
    _channelCounterpartOhIds[channelId] = ohId;
    if (endpoint != null) {
      _channelCounterpartOhEndpoints[channelId] = endpoint;
    }
    final existing = _channelCounterpartOhSet[channelId];
    if (existing == null || existing.isEmpty) {
      _channelCounterpartOhSet[channelId] = [
        _CounterpartOh(ohId: ohId, endpoint: endpoint),
      ];
    }
  }

  /// The mailboxes of [descriptors], a contact's, that can be deposited into
  /// on the running protocol.
  List<OHDescriptor> _contactMailboxes(List<OHDescriptor> descriptors) => [
    for (final d in descriptors)
      if (OHRegistration.isContactMailbox(
        d.handleId,
        d.authPublicKey,
        protocol24: protocol24,
      ))
        d,
  ];

  /// Channels whose stored contact is of the other protocol: they look for it
  /// as in pairing, whatever their role.
  final Set<String> _contactLost = {};

  /// After the flag day all channels look for their contact at once, so only
  /// so many of them make their first read and publish at a time.
  static const int maxContactSearches = 3;
  final Set<String> _searching = {};

  /// How long a place stays taken after a first read answered at once.
  static const Duration searchPlacePause = Duration(seconds: 5);
  final Map<String, Timer> _searchPlaceTimers = {};
  final List<String> _searchQueue = [];

  /// The channels of [_contactLost] that hold one of those places.
  @visibleForTesting
  Set<String> get contactSearches => Set.unmodifiable(_searching);

  /// Takes a place for the search of [channelId], or queues it.
  bool _takeSearchPlace(String channelId) {
    if (_searching.contains(channelId)) return true;
    if (_searching.length >= maxContactSearches) {
      if (!_searchQueue.contains(channelId)) _searchQueue.add(channelId);
      return false;
    }
    _searchQueue.remove(channelId);
    _searching.add(channelId);
    return true;
  }

  /// Gives the place of [channelId] back, to the next one waiting.
  void _endSearch(String channelId) {
    _searchPlaceTimers.remove(channelId)?.cancel();
    _searchQueue.remove(channelId);
    if (!_searching.remove(channelId) || _disconnected) return;
    while (_searching.length < maxContactSearches && _searchQueue.isNotEmpty) {
      unawaited(_publishRendezvous(_searchQueue.removeAt(0)));
    }
  }

  /// Restores the persisted contact of [channelId], as far as it is of the
  /// running protocol.
  void _restoreCounterpart(
    String channelId,
    List<int>? ohId,
    String? endpoint,
    List<OHDescriptor>? set,
  ) {
    final usable = _contactMailboxes(set ?? const []);
    if (usable.isNotEmpty) _replaceCounterpartOhSet(channelId, usable);
    // the primary id comes without key; the set has it
    final listed = set
        ?.where((d) => ohId != null && _sameBytes(d.handleId, ohId))
        .firstOrNull;
    if (ohId != null &&
        OHRegistration.isContactMailbox(
          ohId,
          listed?.authPublicKey,
          protocol24: protocol24,
        )) {
      _seedPrimaryCounterpartOh(channelId, ohId, endpoint);
    }
    if ((ohId != null || (set?.isNotEmpty ?? false)) &&
        !_hasCounterpartOh(channelId)) {
      _contactLost.add(channelId);
    }
  }

  /// Replaces the counterpart OH set for [channelId] with [descriptors] (deduplicated
  /// by OH id, order preserved) and re-points the primary at the first entry.
  /// Returns true when the set actually changed.
  bool _replaceCounterpartOhSet(
    String channelId,
    List<OHDescriptor> descriptors,
  ) {
    final deduped = <_CounterpartOh>[];
    for (final d in descriptors) {
      if (d.handleId.length != GarlicHop.nodeIdLength) continue;
      if (deduped.any((e) => _sameBytes(e.ohId, d.handleId))) continue;
      deduped.add(
        _CounterpartOh(
          ohId: d.handleId,
          endpoint: d.serverEndpoint,
          authPublicKey: d.authPublicKey,
        ),
      );
    }
    if (deduped.isEmpty) return false;
    final previous = _channelCounterpartOhSet[channelId];
    if (previous != null &&
        previous.length == deduped.length &&
        List.generate(
          previous.length,
          (i) =>
              _sameBytes(previous[i].ohId, deduped[i].ohId) &&
              previous[i].endpoint == deduped[i].endpoint &&
              _sameBytes(
                previous[i].authPublicKey ?? const [],
                deduped[i].authPublicKey ?? const [],
              ),
        ).every((x) => x)) {
      return false; // identical — a duplicate announce
    }
    _channelCounterpartOhSet[channelId] = deduped;
    _lostSearch.close(channelId);
    for (final old in previous ?? const <_CounterpartOh>[]) {
      if (!deduped.any((t) => _sameBytes(t.ohId, old.ohId))) {
        _expiredTargets.remove(_hexEncode(old.ohId));
      }
    }
    _channelCounterpartOhIds[channelId] = deduped.first.ohId;
    final primaryEndpoint = deduped.first.endpoint;
    if (primaryEndpoint != null) {
      _channelCounterpartOhEndpoints[channelId] = primaryEndpoint;
    }
    return true;
  }

  /// The distinct own OH descriptors of [channelId] (T42) — the payload of an
  /// `oh_update` announce. Only OHs with a known host endpoint are included:
  /// a descriptor without an endpoint carries no place for the partner to
  /// deposit to.
  List<OHDescriptor> _ownDescriptorsFor(String channelId) {
    final out = <OHDescriptor>[];
    for (final oh in _registeredOHs) {
      if (oh.channelId != channelId || !oh.isDerived) continue;
      final endpoint = oh.serverEndpoint;
      if (endpoint == null) continue;
      if (out.any((d) => _sameBytes(d.handleId, oh.ohId))) continue;
      out.add(
        OHDescriptor(
          serverEndpoint: endpoint,
          handleId: oh.ohId,
          authPublicKey: oh.keypair.publicKeyBytes,
        ),
      );
    }
    return out;
  }

  /// How long a HANDLE_EXPIRED receipt sends the paths to its mailbox to the
  /// host.
  static const Duration expiredTargetLifetime = Duration(minutes: 10);

  /// T234: counterpart mailbox id (hex) → when the last HANDLE_EXPIRED receipt
  /// for it arrived ([_elapsed]). Kept in memory only.
  final Map<String, Duration> _expiredTargets = {};

  late final _lostSearch = LostMailboxSearch(() => _elapsed());

  /// Whether a path to [target] ends at its host.
  bool _endsAtHost(_CounterpartOh? target) {
    if (target == null) return false;
    if (target.isPrevious) return true;
    final since = _expiredTargets[_hexEncode(target.ohId)];
    return since != null && _elapsed() - since < expiredTargetLifetime;
  }

  bool _primaryEndsAtHost(String channelId) =>
      _endsAtHost(_channelCounterpartOhSet[channelId]?.firstOrNull);

  /// How long after the call a sign may still be encrypted.
  static const Duration signDeadline = Duration(seconds: 5);

  /// Channel ratchet sessions (MS03b), keyed by channel id. Stored as
  /// futures because session initialization is async while [addChannelKeys]
  /// is sync; consumers await the future right before encrypt/decrypt.
  final Map<String, Future<RatchetSession>> _ratchetSessions = {};

  /// Restores a channel's persisted state into this worker so
  /// sendMessage/fetchMessages can use it.
  ///
  /// T111 — the worker owns channel state; this is a RESTORE, not an
  /// assignment. The first call for a [channelId] adopts the snapshot; every
  /// later call may only fill gaps. Concretely, for a channel already known
  /// ([knowsChannel]):
  ///
  /// - the encryption key is kept (it is derived from the channel secret, so
  ///   a re-registration carries the same bytes — a differing one is a bug
  ///   and is logged, not applied),
  /// - the rendezvous display name is only updated when one is supplied
  ///   ([ownDisplayName] non-null); a caller that does not know it must not
  ///   blank the name already being published,
  /// - the partner's mailbox set is kept whenever ANY is live (it is grown by
  ///   `oh_update` and the T44 rendezvous lookup),
  /// - the ratchet session and the garlic session are kept — a live session
  ///   is always at least as advanced as a persisted snapshot.
  ///
  /// So a caller that knows only part of a channel's state can no longer cost
  /// the worker the rest of it (the H8 bug class).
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
    // `add` returns false for a channel we already hold live state for.
    final isFirstRegistration = _restoredChannels.add(channelId);
    final liveKey = _channelEncryptionKeys[channelId];
    if (liveKey == null) {
      _channelEncryptionKeys[channelId] = encryptionKey;
      _fetchKeyed(channelId);
    } else if (!_sameBytes(liveKey, encryptionKey)) {
      RpLog.info(
        'RedPandaLightClient: ignoring a re-registration of channel '
        '$channelId with a DIFFERENT encryption key — the live key wins '
        '(the channel id is derived from the secret, so this is a wiring bug)',
      );
    }
    // T44: register the rendezvous state (QR v4). Without the channel secret
    // (legacy caller) the rendezvous DHT layer stays dormant for this channel.
    if (channelSecret != null && channelSecret.length == 32) {
      _rendezvous.register(
        channelId,
        channelSecret: channelSecret,
        isCreator: isChannelCreator,
        ownName: ownDisplayName,
      );
    } else if (channelSecret != null) {
      // A non-null but wrong-length secret silently disables rendezvous for
      // this channel — surface it so a wiring bug (e.g. mis-sized bytes) is
      // visible instead of a channel that quietly can't heal over the DHT.
      RpLog.info(
        'RedPandaLightClient: ignoring channelSecret for $channelId — '
        'expected 32 bytes, got ${channelSecret.length}; rendezvous disabled',
      );
    }
    // T42/T111: restore the persisted counterpart mailbox set (multi-OH first, then
    // the primary) ONLY while no live mailbox is known for the channel. Every
    // other source of a counterpart mailbox — the in-band `oh_update` announce and
    // the T44 rendezvous lookup — is newer by construction, so a
    // re-registration from persisted data must not undo it. The primary used
    // to be re-pointed unconditionally here, which let a re-register carrying
    // a stale row silently redirect every single-target send (garlic, RGB
    // reply, channel-ACK) at a dead mailbox.
    final liveCounterpartOhSet = _channelCounterpartOhSet[channelId];
    if (liveCounterpartOhSet == null || liveCounterpartOhSet.isEmpty) {
      _restoreCounterpart(
        channelId,
        counterpartOhId,
        counterpartOhEndpoint,
        counterpartOhSet,
      );
    }
    // T234: the redundancy sweep runs in the poll loop, also for a channel
    // whose mailboxes have all expired.
    _startPolling();
    // MS05: the garlic session snapshot is adopted on the first registration
    // only — outstanding tags are consumed and the pending RGB is replaced by
    // live traffic, so re-applying a snapshot could resurrect a burnt tag.
    if (isFirstRegistration) {
      _restoreGarlicSession(channelId, sessionTags, pendingRgbHex);
    }
    // A live session is always at least as advanced as any persisted state,
    // so re-registrations never replace it.
    if (!isChannelCreator) _scannedChannels.add(channelId);
    _ratchetSessions.putIfAbsent(channelId, () async {
      if (ratchetState != null) {
        try {
          return RatchetSession.fromJson(ratchetState);
        } on FormatException catch (e) {
          RpLog.info(
            'RedPandaLightClient: discarding unreadable ratchet state for '
            'channel $channelId (${e.runtimeType}), the chat cannot go on',
          );
          // Not from the channel key again: whoever holds the QR code could
          // then read and write the chat.
          return RatchetSession.create(
            channelKey: crypto.random.bytes(crypto.e2e.aead.keyLength),
            isChannelCreator: isChannelCreator,
            pairable: false,
          );
        }
      }
      return RatchetSession.create(
        channelKey: encryptionKey,
        isChannelCreator: isChannelCreator,
      );
    });
  }

  /// Restores persisted reverse-garlic session state (MS05). Called only on
  /// the first registration of a channel (the caller owns that guard) —
  /// live state is always at least as advanced as anything persisted.
  void _restoreGarlicSession(
    String channelId,
    Map<String, int>? sessionTags,
    String? pendingRgbHex,
  ) {
    sessionTags?.forEach((tagHex, createdAtMs) {
      _sessionTagStore.store(tagHex, channelId, createdAtMs: createdAtMs);
    });
    if (pendingRgbHex != null) {
      try {
        final rgb = ReverseGarlicBlock.deserialize(_hexDecode(pendingRgbHex));
        _pendingRgbs[channelId] = rgb;
        // on protocol 23 an expired block is left to the next send
        if (protocol24 ? !_replyBlockUsable(rgb) : rgb.suite != null) {
          _dropReplyBlock(channelId);
        }
      } on FormatException catch (e) {
        RpLog.info(
          'RedPandaLightClient: discarding unreadable persisted RGB for '
          'channel $channelId (${e.runtimeType})',
        );
        if (protocol24) _emitGarlicSession(channelId);
      }
    }
  }

  /// A block under a SUNSET suite is used only while no mailbox of the partner
  /// is known; otherwise it is dropped unused (protocol 24).
  void _dropSunsetReplyBlock(String channelId) {
    final suite = _pendingRgbs[channelId]?.suite;
    final policy = _cryptoState?.policy?.current;
    if (suite == null ||
        policy == null ||
        policy.stateOf(suite) != SuiteState.sunset) {
      return;
    }
    final forward =
        _channelCounterpartOhSet[channelId]?.any(
          (t) => t.ohId.length == GarlicHop.nodeIdLength,
        ) ??
        false;
    if (!forward) return;
    RpLog.info(
      'RedPandaLightClient: reply path of channel $channelId uses a suite '
      'that is being phased out, using the forward path',
    );
    _dropReplyBlock(channelId);
  }

  /// Whether [rgb] is one the protocol in use may reply over: on 23 a block
  /// without a suite, on 24 one with a suite the policy accepts.
  bool _replyBlockUsable(ReverseGarlicBlock rgb) {
    if (!protocol24) return rgb.suite == null && !rgb.isExpired();
    if (!rgb.fitsProtocol24(
      _now().millisecondsSinceEpoch,
      crypto.registry.findOnion,
    )) {
      return false;
    }
    // no policy is in effect before [_dial24] is set
    final policy = _dial24 == null ? null : _cryptoState?.policy?.current;
    return policy == null || policy.accepts(rgb.suite!);
  }

  void _dropReplyBlock(String channelId) {
    _pendingRgbs.remove(channelId);
    _emitGarlicSession(channelId);
    RpLog.info(
      'RedPandaLightClient: dropping the reply path of channel $channelId, '
      'using the forward path',
    );
  }

  /// Publishes the garlic session state of [channelId] (outstanding tags +
  /// pending RGB) so the app layer can persist it (on-device only).
  void _emitGarlicSession(String channelId) {
    final rgb = _pendingRgbs[channelId];
    _emitState(
      GarlicSessionUpdate(
        channelId: channelId,
        sessionTags: _sessionTagStore.tagsForChannel(channelId),
        pendingRgbHex: rgb != null ? _hexEncode(rgb.serialize()) : null,
      ),
    );
  }

  /// The single state channel (see [StateUpdate]). Consumers take the typed
  /// projection they need: `stateUpdates.of<RoutingAckUpdate>()`.
  @override
  Stream<StateUpdate> get stateUpdates => _stateController.stream;

  /// Restores persisted node scores (startup). Live in-memory scores win.
  @override
  void restoreNodeScores(List<NodeScore> scores) {
    _nodeScorer.restore(scores);
  }

  void _emitNodeScores() {
    _emitState(NodeScoreUpdate(_nodeScorer.snapshot()));
  }

  /// Publishes the advanced ratchet state of [channelId] so the app layer
  /// can persist it (on-device only).
  void _emitRatchetState(String channelId, RatchetSession session) {
    _emitState(
      RatchetStateUpdate(channelId: channelId, stateJson: session.toStored()),
    );
  }

  /// Timestamp (ms since epoch) of the last successful mailbox fetch per
  /// channel id. Fed by [_emitFetchStatus]; read by [runChannelDoctor] to
  /// judge how fresh the receiving pipeline is. Purely diagnostic.
  final Map<String, int> _lastFetchOkAtMs = {};

  /// Reports the outcome of one fetch attempt (success AND failure — unlike
  /// [OhMailboxUpdate], which only fires on state changes).
  void _emitFetchStatus(OHRegistration oh, bool success, [String? detail]) {
    if (_givenUp[oh] == true) return;
    if (RpDiag.enabled) {
      _diagFetchStats.polls++;
      if (success) {
        _diagFetchStats.ok++;
      } else {
        _diagFetchStats.failures++;
      }
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final channelId = oh.channelId;
    if (success && channelId != null) {
      _lastFetchOkAtMs[channelId] = nowMs;
      _groups[channelId]?.fetchOks++;
    }
    _emitState(
      OhFetchStatus(
        ohId: oh.ohId,
        channelId: oh.channelId,
        success: success,
        atMs: nowMs,
        detail: detail,
      ),
    );
  }

  /// Currently registered/restored OHs (read-only view, for tests).
  List<OHRegistration> get registeredOutboundHandles =>
      List.unmodifiable(_registeredOHs);

  /// True between [beginStateRestore] and [completeStateRestore]. A caller
  /// that restores nothing never sets it.
  bool _restorePending = false;

  @override
  void beginStateRestore() => _restorePending = true;

  @override
  void completeStateRestore() => _restorePending = false;

  @override
  Future<void> restoreOutboundHandle(OHRegistration registration) async {
    final alreadyKnown = _registeredOHs.any(
      (oh) => _sameBytes(oh.ohId, registration.ohId),
    );
    if (alreadyKnown) return;

    if (_isOtherProtocol(registration)) {
      if (!_inactiveOHs.any((oh) => _sameBytes(oh.ohId, registration.ohId))) {
        _inactiveOHs.add(registration);
      }
      _startPolling();
      return;
    }
    if (registration.isDerived && _isExpired(registration)) {
      _expiredAtRestore.add(_hexEncode(registration.ohId));
    }
    _registeredOHs.add(registration);
    _startPolling();
  }

  @override
  Future<void> releaseOutboundHandle(OHRegistration registration) async =>
      releaseOwnHandle(registration.ohId);

  /// See [releaseOutboundHandle]; by id, as the worker is told.
  void releaseOwnHandle(List<int> ohId) {
    _inactiveOHs.removeWhere((oh) => _sameBytes(oh.ohId, ohId));
    for (final oh in List.of(_registeredOHs)) {
      if (!_sameBytes(oh.ohId, ohId)) continue;
      _givenUp[oh] = true;
      _dropOwnHandle(oh, 'not needed');
    }
  }

  /// Byte-wise equality (OH ids, channel keys).
  static bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  String? _ownName;

  /// Channels whose QR code this device scanned.
  final Set<String> _scannedChannels = {};

  @override
  void setOwnName(String? name) => _ownName = name;

  /// The own name, if the message [session] encrypts next may carry it.
  Future<String?> _nameToAttach(
    String channelId,
    RatchetSession session,
  ) async {
    final name = _ownName;
    final key = _channelEncryptionKeys[channelId];
    if (name == null ||
        name.isEmpty ||
        utf8.encode(name).length > maxSenderNameBytes ||
        key == null) {
      return null;
    }
    return await session.sendsBeyondCode(key) ? name : null;
  }

  @override
  Future<String> sendMessage(
    String conversationId,
    MessageBody body, {
    String? messageId,
    int? sentAtMs,
    Set<String>? onlyMemberIds,
  }) async {
    final group = _groups[conversationId];
    // A reaction says nothing else.
    if (body.reaction != null) {
      body = MessageBody(text: '', reaction: body.reaction);
    }
    // Pictures are for 1:1 chats, and only a readable one is sent on.
    if (body.picture != null &&
        (group != null || body.picture is! ShownPicture)) {
      throw DepositException(DepositStatus.badRequest);
    }
    if (group != null) {
      return _sendToGroup(
        group,
        body,
        messageId: messageId,
        sentAtMs: sentAtMs,
        onlyMemberIds: onlyMemberIds,
      );
    }
    return _sendToChannel(
      conversationId,
      body,
      messageId: messageId,
      sentAtMs: sentAtMs,
    );
  }

  Uint8List? _replyId(MessageBody body) {
    final id = body.replyTo;
    if (id == null || !Reaction.isMessageId(id)) return null;
    return Uint8List.fromList(_hexDecode(id));
  }

  Future<String> _sendToChannel(
    String channelId,
    MessageBody body, {
    String? messageId,
    int? sentAtMs,
  }) async {
    // Review G4: a send that stops early must not report the previous one.
    lastOwnRgbShape = OwnReplyPathShape.none;
    // Resolve a stable 16-byte message id. Callers (e.g. the retry queue) pass
    // the same id on every attempt so re-sends deduplicate at the receiver via
    // the ChannelMessage.message_id carried inside the encrypted payload. A
    // fresh random IV per attempt is fine — the inner id is the dedup key.
    final Uint8List messageIdBytes;
    if (messageId != null && messageId.isNotEmpty) {
      messageIdBytes = Uint8List.fromList(_hexDecode(messageId));
    } else {
      final random = Random.secure();
      messageIdBytes = Uint8List.fromList(
        List<int>.generate(16, (_) => random.nextInt(256)),
      );
    }
    final messageIdHex = _hexEncode(messageIdBytes);
    final removals = _unregistrations[channelId];

    final encKey = _channelEncryptionKeys[channelId];
    if (encKey == null) {
      // Channel keys not yet registered in the network layer. The message
      // stays pending in the app database; the retry queue re-sends it once
      // the keys have been registered.
      throw GroupNotRegisteredException(
        channelId,
        'sendMessage: channel $channelId has no encryption keys registered',
      );
    }

    // T27: an own send starts/extends the active-conversation window — a
    // reply is likely, so the mailbox poll switches to the fast cadence.
    _notePollActivity();

    // With nowhere to send, fail before the ratchet moves: the message is
    // retried until the contact is found.
    final reply = _pendingRgbs[channelId];
    if (!_hasCounterpartOh(channelId) &&
        (reply == null ||
            !_replyBlockUsable(reply) ||
            _onion.blockPath(reply) == null)) {
      if (_sendablePeers.isEmpty) {
        throw StateError('sendMessage: no active peer available');
      }
      RpLog.info(
        'RedPandaLightClient: sendMessage() channel $channelId has no known '
        'counterpart OH — message stays pending for retry',
      );
      // of the chats waiting for their search, one that is written to is next
      if (_searchQueue.remove(channelId)) _searchQueue.insert(0, channelId);
      unawaited(_recoverViaRendezvous(channelId));
      throw UnknownCounterpartException(channelId);
    }

    // MS05: attach a fresh Reverse Garlic Block when this channel has an own
    // OH mailbox to reply to — one RGB per message (master spec MS05, OQ 2),
    // so the partner always holds a fresh return path.
    // Build the inner ChannelMessage (message_id + timestamp + content +
    // optional reply path) and encrypt it into a v4 payload with the channel
    // ratchet (MS03b): the AES-GCM key is the per-message key MK_n, not the
    // static K_enc.
    // Nothing is encrypted for a send which cannot leave.
    if (_sendablePeers.isEmpty) {
      throw StateError('sendMessage: no active peer available');
    }
    _dropSunsetReplyBlock(channelId);
    final timestampMs = sentAtMs ?? DateTime.now().millisecondsSinceEpoch;
    ChannelMessage messageWith(ReverseGarlicBlock? reply, [String? name]) =>
        ChannelMessage(
          messageId: messageIdBytes,
          timestampMs: timestampMs,
          content: body.text,
          picture: body.picture,
          replyTo: _replyId(body),
          reaction: body.reaction,
          replyPath: reply?.serialize(),
          senderName: name,
        );
    final rgb = _fitOwnRgb(channelId, _buildOwnRgb(channelId), messageWith);
    if (rgb != null) _commitOwnRgb(channelId, rgb);
    lastOwnRgbShape = rgb == null
        ? OwnReplyPathShape.none
        : _endsAtOwnHost(channelId, rgb.hops)
        ? OwnReplyPathShape.hostClosed
        : OwnReplyPathShape.open;
    var channelMessage = messageWith(rgb);
    final session = await _ratchetSessions[channelId]!;
    final name = await _nameToAttach(channelId, session);
    if (name != null) {
      ({_RouteKind kind, bool acked}) routeOf(ChannelMessage message) =>
          _routeFor(
            channelId,
            MessageCryptoV4.minPayloadLength + message.encode().length,
          );
      // The name costs a message neither its place in one cell nor the R-ACK.
      final named = messageWith(rgb, name);
      if (routeOf(named) == routeOf(channelMessage)) channelMessage = named;
    }
    final payload = await _batches.whenStored(
      channelId,
      () => session.encrypt(channelMessage, channelId),
    );
    if (_unregistrations[channelId] != removals) {
      throw StateError('sendMessage: channel $channelId was removed');
    }
    // Persist immediately: the sending chain has advanced even if the
    // deposit below fails — a retry re-encrypts with the next message key.
    _emitRatchetState(channelId, session);

    // Send to a connected peer (best available). The node routes garlic
    // packets toward their first hop / deposits direct puts locally or
    // forwards them (MS02b), so any connected Full Node works.
    final activePeer = _sendablePeers.firstOrNull;

    if (activePeer == null) {
      // No connected Full Node — the retry queue will try again later.
      throw StateError('sendMessage: no active peer available');
    }

    lastSendViaRgb = false;
    lastSendAckRequested = false;

    // MS05: reply over the partner's reverse garlic block when a valid one
    // is pending — the reply reaches their OH mailbox without us needing to
    // know (or pick a path to) it.
    final pendingRgb = _pendingRgbs[channelId];
    if (pendingRgb != null) {
      if (!_replyBlockUsable(pendingRgb)) {
        // OQ 3: expired RGB → discard it and fall back to the forward path.
        _dropReplyBlock(channelId);
      } else if (_onion.blockPath(pendingRgb) == null) {
        // kept: a hop of it cannot be used
      } else if (_routeFor(channelId, payload.length).kind ==
          _RouteKind.viaRgb) {
        await _sendViaRgb(
          activePeer,
          pendingRgb,
          payload,
          channelId,
          messageIdHex: messageIdHex,
          ways: AttemptWays(channelId, messageIdHex, _emitState),
        );
        if (_unregistrations[channelId] == removals) {
          _pendingRgbs.remove(channelId); // single-use
          _emitGarlicSession(channelId);
        }
        return messageIdHex;
      } else {
        RpLog.info(
          'RedPandaLightClient: sendMessage() payload of ${payload.length} '
          'bytes exceeds the tagged reply budget (or only the forward path '
          'keeps its R-ACK), using the forward path',
        );
      }
    }

    // T45: garlic-only deposit into the counterpart's mailbox set. A deposit is NEVER
    // sent as a direct FlaschenpostPut anymore — the connected node must not be
    // able to observe every deposit pattern (MS04 privacy; binding user
    // decision 2026-07-20: Garlic ALWAYS, one hop-disjoint route per counterpart OH).
    // Each known counterpart OH gets its own garlic route with forward hops kept
    // disjoint across routes (best-effort anti-correlation); a degenerate net
    // with no relay candidates routes the packet through the connected node
    // itself (uniform garlic — still command 142, never a direct 141 deposit).
    final targets =
        _channelCounterpartOhSet[channelId]
            ?.where((t) => t.ohId.length == GarlicHop.nodeIdLength)
            .toList(growable: false) ??
        const <_CounterpartOh>[];
    if (targets.isEmpty) {
      // No known counterpart OH — no route can be built. Keep the message pending
      // (the app retries it) and kick off a rendezvous DHT recovery so a later
      // retry finds the counterpart's current mailboxes (T44).
      RpLog.info(
        'RedPandaLightClient: sendMessage() channel $channelId has no known '
        'counterpart OH — message stays pending for retry',
      );
      unawaited(_recoverViaRendezvous(channelId));
      // Not UnknownCounterpartException: the ratchet has moved, so this try
      // counts.
      throw DepositException('no route without a mailbox of the partner');
    }
    await _depositViaGarlicToAll(
      activePeer,
      targets,
      payload,
      channelId,
      messageIdHex: messageIdHex,
      ways: AttemptWays(channelId, messageIdHex, _emitState),
      everyReceipt: body.reaction == null,
    );
    return messageIdHex;
  }

  /// How long [runLoopbackTest] waits for the test message to come back.
  /// Matches the MS-MH hard delivery budget (60 s).
  static const Duration loopbackTimeout = Duration(seconds: 60);

  @override
  Future<LoopbackResult> runLoopbackTest(
    String channelId, {
    Duration timeout = loopbackTimeout,
  }) async {
    final result = await _runLoopbackTest(channelId, timeout: timeout);
    RpDiag.emit(DiagEvt.loopbackResult, {
      DiagKey.channel: channelId,
      DiagKey.ok: result.success,
      DiagKey.rttMs: result.roundtripMs,
      DiagKey.hopCount: result.hopCount,
      DiagKey.error: result.error,
    });
    return result;
  }

  Future<LoopbackResult> _runLoopbackTest(
    String channelId, {
    required Duration timeout,
  }) async {
    final ownOh = _ownOhFor(channelId);
    if (ownOh == null) {
      return const LoopbackResult.failed('no own mailbox registered');
    }
    final encKey = _channelEncryptionKeys[channelId];
    if (encKey == null) {
      return const LoopbackResult.failed('channel keys not registered');
    }
    final activePeer = _sendablePeers.firstOrNull;
    if (activePeer == null) {
      return const LoopbackResult.failed('not connected to any node');
    }

    // The test message is encrypted with the static channel key (v3), NOT
    // the ratchet: ratchet chains are asymmetric between the two devices, so
    // a self-addressed v4 payload could never be decrypted on fetch — and
    // the ratchet must not advance for a diagnostic message anyway. The
    // fetch pipeline decrypts a v3 item with the same static key and accepts
    // it only as this self-test: untagged, with a message id that is still
    // pending in [_pendingLoopbacks].
    final random = Random.secure();
    final messageIdBytes = Uint8List.fromList(
      List<int>.generate(16, (_) => random.nextInt(256)),
    );
    final messageIdHex = _hexEncode(messageIdBytes);
    final payload = await MessageCryptoV3.encrypt(
      ChannelMessage(
        messageId: messageIdBytes,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        content: _loopbackContent,
      ),
      encKey,
      channelId,
    );

    // Bound the map: evict the oldest (stale) entries first — Dart maps
    // iterate in insertion order.
    while (_pendingLoopbacks.length >= _maxPendingLoopbacks) {
      _pendingLoopbacks.remove(_pendingLoopbacks.keys.first);
    }
    final completer = Completer<void>();
    _pendingLoopbacks[messageIdHex] = completer;
    final started = DateTime.now();

    // Deposit into the OWN mailbox over the same garlic path a regular send
    // uses (T45: NEVER a direct FlaschenpostPut — with no relay candidate the
    // route goes through the connected node itself). T41: retry over FRESH,
    // disjoint hops when the round trip does not complete, so a single dead
    // relay hop cannot make a healthy channel look broken (realnet
    // 2026-07-18). Over a genuine relay path the deposit requests an R-ACK, so
    // the [NodeScorer] learns which hops delivered and steers later routes
    // around a bad one (option b); a self-hop has no return path.
    const maxAttempts = 2;
    final attemptTimeout = Duration(
      milliseconds: (timeout.inMilliseconds / maxAttempts).round(),
    );
    final triedNodeIds = <String>{};
    var lastHopCount = 0;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      final route = _garlicRoute(
        activePeer,
        ohEndpoint: ownOh.serverEndpoint,
        excludeNodeIds: triedNodeIds,
        endAtHost: !ownOh.isDerived,
      );
      if (route == null) {
        _pendingLoopbacks.remove(messageIdHex);
        return const LoopbackResult.failed('no route to own mailbox');
      }
      lastHopCount = route.selfHop ? 0 : route.path.length;
      for (final hop in route.path.hops) {
        triedNodeIds.add(_hexEncode(hop.nodeId));
      }
      try {
        await _sendViaGarlic(
          activePeer,
          route.path,
          ownOh.ohId,
          payload,
          channelId,
          messageIdHex: route.selfHop ? null : messageIdHex,
          diagKind: 'loopback',
          diagMessageIdHex: messageIdHex,
          targetHost: ownOh.serverEndpoint,
          diagRouteIndex: attempt,
        );
      } catch (e) {
        _pendingLoopbacks.remove(messageIdHex);
        return LoopbackResult.failed(
          'deposit failed: $e',
          hopCount: lastHopCount,
        );
      }

      // Pull the next mailbox poll forward so the result does not wait for
      // the idle cadence; the active window keeps polling fast afterwards.
      _notePollActivity();
      _schedulePoll(const Duration(seconds: 1));

      try {
        await completer.future.timeout(attemptTimeout);
        return LoopbackResult.ok(
          roundtripMs: DateTime.now().difference(started).inMilliseconds,
          hopCount: lastHopCount,
        );
      } on TimeoutException {
        // No round trip yet — retry over fresh, disjoint hops (or give up
        // after the last attempt). The entry stays registered so a late
        // arrival is still swallowed.
      }
    }
    return LoopbackResult.failed(
      'not received within ${timeout.inSeconds}s',
      hopCount: lastHopCount,
    );
  }

  /// A successful mailbox fetch newer than this counts as green in the
  /// doctor's "last fetch" stage (roughly three idle poll cycles).
  static const Duration _doctorFetchFreshWindow = Duration(seconds: 90);

  /// A last successful fetch older than [_doctorFetchFreshWindow] but newer
  /// than this counts as amber; older than this is red.
  static const Duration _doctorFetchStaleWindow = Duration(minutes: 5);

  @override
  Future<ChannelDoctorReport> runChannelDoctor(
    String channelId, {
    Duration timeout = loopbackTimeout,
  }) async {
    final stages = <DoctorStage>[];
    final sw = Stopwatch()..start();

    // Stage 1+2 PER own OH mailbox (T42 multi-OH): a "Host node reachable"
    // and an "Own mailbox announced" traffic light for EACH own mailbox, so a
    // dead host on one mailbox shows red while the redundant mailbox stays
    // green. A " N/M" suffix disambiguates when more than one mailbox exists;
    // with a single mailbox the names are unchanged.
    final ownOhs = _registeredOHs
        .where((oh) => oh.channelId == channelId)
        .toList(growable: false);
    final verifiedCount = _sendablePeers.length;
    if (ownOhs.isEmpty) {
      stages.add(
        verifiedCount > 0
            ? _stage(
                'Host node reachable',
                DoctorStatus.warn,
                sw,
                'No own mailbox yet, so no dedicated host node. '
                    'Connected to $verifiedCount node(s).',
              )
            : _stage(
                'Host node reachable',
                DoctorStatus.fail,
                sw,
                'Not connected to any node.',
              ),
      );
      sw
        ..reset()
        ..start();
      stages.add(
        _stage(
          'Own mailbox announced',
          DoctorStatus.fail,
          sw,
          'No own mailbox for this chat yet.',
        ),
      );
    } else {
      for (var i = 0; i < ownOhs.length; i++) {
        final ownOh = ownOhs[i];
        final suffix = ownOhs.length > 1 ? ' ${i + 1}/${ownOhs.length}' : '';
        final endpoint = ownOh.serverEndpoint;

        // Host-reachable stage.
        sw
          ..reset()
          ..start();
        if (endpoint != null) {
          final hostPeer = _livePeerFor(endpoint);
          if (hostPeer != null && hostPeer.canSendCommands) {
            stages.add(
              _stage(
                'Host node reachable$suffix',
                DoctorStatus.ok,
                sw,
                'Connected to $endpoint (handshake verified).',
              ),
            );
          } else if (hostPeer != null && !hostPeer.isDisconnected) {
            stages.add(
              _stage(
                'Host node reachable$suffix',
                DoctorStatus.warn,
                sw,
                'Connecting to host node $endpoint…',
              ),
            );
          } else {
            stages.add(
              _stage(
                'Host node reachable$suffix',
                DoctorStatus.fail,
                sw,
                'Host node $endpoint is not connected.',
              ),
            );
          }
        } else {
          stages.add(
            verifiedCount > 0
                ? _stage(
                    'Host node reachable$suffix',
                    DoctorStatus.warn,
                    sw,
                    'Own mailbox has no recorded host node. '
                        'Connected to $verifiedCount node(s).',
                  )
                : _stage(
                    'Host node reachable$suffix',
                    DoctorStatus.fail,
                    sw,
                    'Not connected to any node.',
                  ),
          );
        }

        // Announce/validity stage.
        sw
          ..reset()
          ..start();
        final remaining = Duration(
          milliseconds:
              ownOh.expiresAtMs - DateTime.now().millisecondsSinceEpoch,
        );
        if (remaining.isNegative || remaining == Duration.zero) {
          stages.add(
            _stage(
              'Own mailbox announced$suffix',
              DoctorStatus.fail,
              sw,
              'Registration expired ${_fmtDuration(-remaining)} ago.',
            ),
          );
        } else if (remaining <= renewalThreshold) {
          stages.add(
            _stage(
              'Own mailbox announced$suffix',
              DoctorStatus.warn,
              sw,
              'Registration renews soon (valid for '
                  '${_fmtDuration(remaining)}).',
            ),
          );
        } else {
          stages.add(
            _stage(
              'Own mailbox announced$suffix',
              DoctorStatus.ok,
              sw,
              'Announced on ${endpoint ?? 'a node'}, valid for '
                  '${_fmtDuration(remaining)}.',
            ),
          );
        }
      }
    }

    // Stage 3: counterpart mailboxes known (required for sending). Reports
    // how many of the partner's mailboxes we can deposit into (T42 fan-out).
    sw
      ..reset()
      ..start();
    final counterpartSet =
        _channelCounterpartOhSet[channelId] ?? const <_CounterpartOh>[];
    if (counterpartSet.isEmpty) {
      stages.add(
        _stage(
          "Recipient's mailbox known",
          DoctorStatus.warn,
          sw,
          "Recipient's mailbox unknown — scan their QR code to enable "
              'sending. Receiving still works.',
        ),
      );
    } else {
      final endpoints = counterpartSet
          .map((p) => p.endpoint)
          .whereType<String>()
          .toList(growable: false);
      stages.add(
        _stage(
          "Recipient's mailbox known",
          DoctorStatus.ok,
          sw,
          counterpartSet.length == 1
              ? (endpoints.isNotEmpty
                    ? "Recipient's mailbox on ${endpoints.first}."
                    : "Recipient's mailbox id known.")
              : '${counterpartSet.length} recipient mailboxes known'
                    '${endpoints.isNotEmpty ? ' (${endpoints.join(', ')})' : ''}.',
        ),
      );
    }

    // Stage 4: Last successful fetch age.
    sw
      ..reset()
      ..start();
    final lastOk = _lastFetchOkAtMs[channelId];
    if (lastOk == null) {
      stages.add(
        _stage(
          'Last fetch success',
          DoctorStatus.warn,
          sw,
          'No successful mailbox check since app start.',
        ),
      );
    } else {
      final age = Duration(
        milliseconds: DateTime.now().millisecondsSinceEpoch - lastOk,
      );
      final status = age <= _doctorFetchFreshWindow
          ? DoctorStatus.ok
          : age <= _doctorFetchStaleWindow
          ? DoctorStatus.warn
          : DoctorStatus.fail;
      stages.add(
        _stage(
          'Last fetch success',
          status,
          sw,
          'Last successful mailbox check ${_fmtDuration(age)} ago.',
        ),
      );
    }

    // Stage 5: Loopback self-test (reuses the T20 path end to end).
    sw
      ..reset()
      ..start();
    final loopback = await runLoopbackTest(channelId, timeout: timeout);
    final loopbackMs = loopback.roundtripMs ?? sw.elapsedMilliseconds;
    stages.add(
      loopback.success
          ? DoctorStage(
              name: 'Loopback self-test',
              status: DoctorStatus.ok,
              durationMs: loopbackMs,
              detail:
                  'Round trip in ${(loopbackMs / 1000).toStringAsFixed(1)} s '
                  'via ${loopback.hopCount} relay hop(s).',
            )
          : DoctorStage(
              name: 'Loopback self-test',
              status: DoctorStatus.fail,
              durationMs: loopbackMs,
              detail: 'Failed. ${plainReason(loopback.error ?? '')}',
            ),
    );

    // T234: how far the channel has moved to derived mailbox ids.
    sw
      ..reset()
      ..start();
    final ownDerived = ownOhs.where((oh) => oh.isDerived).length;
    final theirs =
        _channelCounterpartOhSet[channelId] ?? const <_CounterpartOh>[];
    final theirPrevious = theirs.where((t) => t.isPrevious).length;
    final ownPrevious = ownOhs.length - ownDerived;
    stages.add(
      _stage(
        'Mailbox form',
        // Own mailboxes of an earlier app version just run out; they do not
        // hold up the move.
        ownDerived > 0 && theirPrevious == 0
            ? DoctorStatus.ok
            : DoctorStatus.warn,
        sw,
        'Own mailboxes: $ownDerived derived, $ownPrevious earlier. '
            'Contact: ${theirs.length - theirPrevious} derived, '
            '$theirPrevious earlier.',
      ),
    );

    // Stage 6 (T44): Rendezvous — can the channel heal over the DHT if every
    // host node dies? Green once we know the channel secret AND have an own OH
    // set to publish (and therefore a record peers can resolve).
    sw
      ..reset()
      ..start();
    if (!_rendezvous.knows(channelId)) {
      stages.add(
        _stage(
          'Rendezvous',
          DoctorStatus.warn,
          sw,
          'This chat cannot be found again if the mailbox nodes go down. '
              'Add your contact again to fix that.',
        ),
      );
    } else if (_ownDescriptorsFor(channelId).isEmpty) {
      stages.add(
        _stage(
          'Rendezvous',
          DoctorStatus.warn,
          sw,
          'No own mailbox is published yet, so your contact cannot look '
              'it up.',
        ),
      );
    } else {
      stages.add(
        _stage(
          'Rendezvous',
          DoctorStatus.ok,
          sw,
          'Your contact can look up your mailboxes; the chat can recover '
              'even if every mailbox node goes down.',
        ),
      );
    }

    return ChannelDoctorReport(stages);
  }

  /// Builds a [DoctorStage] and stamps it with the elapsed [sw] runtime.
  static DoctorStage _stage(
    String name,
    DoctorStatus status,
    Stopwatch sw,
    String detail,
  ) => DoctorStage(
    name: name,
    status: status,
    durationMs: sw.elapsedMilliseconds,
    detail: detail,
  );

  /// "12 s" / "3 min" / "2 h" / "5 d" — coarse, human-readable duration.
  static String _fmtDuration(Duration d) {
    if (d.inSeconds < 60) return '${d.inSeconds} s';
    if (d.inMinutes < 60) return '${d.inMinutes} min';
    if (d.inHours < 48) return '${d.inHours} h';
    return '${d.inDays} d';
  }

  /// Builds a garlic hop for the connected node [submitVia] itself, or null
  /// when its identity/encryption key are not yet known. Used as the
  /// last-resort single hop in a degenerate network with no other relay
  /// candidates (T45): the node peels its own layer and deposits/forwards
  /// locally. This carries no relay privacy, but keeps the send path a single,
  /// uniform garlic path — a deposit is NEVER a direct FlaschenpostPut.
  OnionPath? _selfHop(
    ActivePeer submitVia, {
    OnionPath along = OnionPath.empty,
  }) {
    // T162 review F1: node id AND key from this connection's own handshake
    // (one public export). The peer repository entry for the address may
    // have been overwritten by another node's peer list with a stale or
    // foreign key the node cannot decrypt with.
    return _onion.hopOf(
      nodeId: submitVia.discoveredNodeId,
      handshakeKey: submitVia.discoveredEncryptionKey,
      along: along,
    );
  }

  /// Selects the forward hop list for one garlic route to a mailbox at
  /// [ohEndpoint] (T45). Prefers genuine relay hops disjoint from
  /// [excludeNodeIds] (sibling routes) and the submit node; when no relay
  /// candidate is left, falls back to routing through the connected node
  /// itself ([selfHop] true). Returns null only when not even a self-hop can
  /// be formed. A self-hop route carries no privacy; it can still request an
  /// R-ACK over a 0-hop return path (the depositing node answers straight into
  /// our own mailbox), which is what [_depositViaGarlicToAll] relies on for
  /// delivery feedback in a degenerate net.
  ({OnionPath path, bool selfHop})? _garlicRoute(
    ActivePeer submitVia, {
    String? ohEndpoint,
    Set<String> excludeNodeIds = const {},
    // T234: the target is a mailbox of an earlier app version, see
    // [_endAtHost].
    bool endAtHost = false,
    // Relays only if too few others do.
    Set<String> keepOut = const {},
  }) {
    final closingNodeId = endAtHost ? _hostNodeId(ohEndpoint) : null;
    var path = _onion.selectPath(
      count: defaultHopCount,
      closingNodeId: closingNodeId,
      excludeAddresses: {submitVia.address, ..._hostAddresses(ohEndpoint)},
      excludeNodeIds: {
        ?submitVia.discoveredNodeId,
        ?_hostNodeId(ohEndpoint),
        ...excludeNodeIds,
      },
      preferWithout: keepOut,
    );
    if (path.isEmpty && excludeNodeIds.isNotEmpty) {
      // Not enough DISJOINT candidates left for this extra route — reuse relay
      // hops rather than degrade to a privacy-less self-hop. Disjointness
      // across routes is best-effort under hop scarcity (fewer than
      // routeCount × hopCount relay candidates).
      path = _onion.selectPath(
        count: defaultHopCount,
        closingNodeId: closingNodeId,
        excludeAddresses: {submitVia.address, ..._hostAddresses(ohEndpoint)},
        excludeNodeIds: {?submitVia.discoveredNodeId, ?_hostNodeId(ohEndpoint)},
        preferWithout: keepOut,
      );
    }
    var selfHop = false;
    if (path.isEmpty) {
      final self = _selfHop(submitVia);
      if (self != null) {
        path = self;
        selfHop = true;
      }
    }
    if (endAtHost) {
      final closed = _endAtHost(path, ohEndpoint);
      if (closed != null) {
        final viaSelf =
            closed.length == 1 &&
            _hexEncode(closed.hops.single.nodeId) == submitVia.discoveredNodeId;
        return (path: closed, selfHop: viaSelf);
      }
    }
    return path.isEmpty ? null : (path: path, selfHop: selfHop);
  }

  /// T45: deposits [payload] into EVERY counterpart OH in [targets], each over
  /// its own garlic route (command 142), never a direct FlaschenpostPut. Each
  /// copy goes to a node of its own, [submitVia] first (see [chooseEntries]).
  /// Relays are disjoint across the routes as far as there are candidates; the
  /// receiver deduplicates by message_id.
  ///
  /// The first copy requests an R-ACK, so that the app re-sends over fresh hops
  /// without one (T39) and the [NodeScorer] learns which hops delivered. With
  /// [everyReceipt] the others ask for one too, each into an own mailbox of its
  /// own; see [AckTagEntry.isSide].
  ///
  /// Throws [DepositException] when not a single route could be built (the
  /// message then stays pending and is retried); a rendezvous recovery is
  /// kicked off so a later retry has fresh targets.
  /// Returns whether at least one copy can arrive: a route to a mailbox of
  /// an earlier app version counts only when it ends at its host (T234).
  Future<bool> _depositViaGarlicToAll(
    ActivePeer submitVia,
    List<_CounterpartOh> targets,
    Uint8List payload,
    String channelId, {
    String? messageIdHex,
    AttemptWays? ways,
    bool everyReceipt = false,
  }) async {
    final usedNodeIds = <String>{};
    var sent = 0;
    var primaryHopCount = 0;
    var primaryAckRequested = false;
    var primaryFailed = false;
    var reachable = false;
    final entries = chooseEntries(
      submitVia,
      _sendablePeers,
      copies: targets.length,
      addressOf: (peer) => peer.address,
      nodeIdOf: (peer) => peer.discoveredNodeId,
      contact: (
        addresses: {for (final t in targets) ..._hostAddresses(t.endpoint)},
        nodeIds: {
          for (final t in targets) ?_hostNodeId(t.endpoint),
          // connected under another address
          for (final t in targets)
            if (t.endpoint case final at?) ?_knownNodeId(at),
        },
      ),
      own: _ownMailboxHosts(),
    );
    // Entries relay only if too few others do.
    final keepOut = {for (final entry in entries) ?entry.discoveredNodeId};
    for (var i = 0; i < targets.length; i++) {
      final target = targets[i];
      if (target.ohId.length != GarlicHop.nodeIdLength) continue;
      final atHost = _endsAtHost(target);
      var entry = entries[i];
      ({OnionPath path, bool selfHop})? routeVia(ActivePeer via) =>
          _garlicRoute(
            via,
            ohEndpoint: target.endpoint,
            excludeNodeIds: usedNodeIds,
            endAtHost: atHost,
            keepOut: keepOut,
          );
      var route = routeVia(entry);
      // A further entry with nothing to relay through would see the deposit.
      if (entry != submitVia && (route == null || route.selfHop)) {
        route = routeVia(entry = submitVia);
      }
      if (route == null) continue;
      // The primary route requests an R-ACK so the send gets delivery feedback
      // (and the app re-sends over fresh hops on a timeout, T39/T41). This is
      // requested even for a self-hop route: the depositing node answers with
      // a RoutingAck (STORED on success, HANDLE_EXPIRED when the OH is not yet
      // hosted / could not be resolved), via a 0-hop return path straight into
      // our own mailbox — so a deposit that races an OH registration in a
      // degenerate net is retried instead of being silently lost.
      final wantAck = i == 0 || everyReceipt;
      final closedBy = atHost ? _closedBy(route.path.hops, target) : null;
      final bool acked;
      try {
        acked = await _sendViaGarlic(
          entry,
          route.path,
          target.ohId,
          keepOut: keepOut,
          payload,
          channelId,
          messageIdHex: wantAck ? messageIdHex : null,
          diagMessageIdHex: messageIdHex,
          targetHost: target.endpoint,
          diagRouteIndex: i,
          closingHostHex: closedBy,
          way: ways == null ? null : (attempt: ways, index: i),
        );
      } on DepositException catch (e) {
        // A payload that exceeds the garlic budget is permanently
        // undeliverable — re-sending the SAME content over any route can
        // never succeed, so surface it instead of retrying forever.
        if (e.isBadRequest) rethrow;
        RpLog.info(
          'RedPandaLightClient: garlic deposit to one counterpart OH for channel '
          '$channelId failed: $e',
        );
        primaryFailed |= i == 0;
        continue;
      } catch (e) {
        RpLog.info(
          'RedPandaLightClient: garlic deposit to one counterpart OH for channel '
          '$channelId failed: $e',
        );
        primaryFailed |= i == 0;
        continue;
      }
      sent++;
      ways?.add(
        index: i,
        entryId: entry.discoveredNodeId,
        hopIds: [for (final hop in route.path.hops) _hexEncode(hop.nodeId)],
        mailboxId: _hexEncode(target.ohId),
        hostId: _hostNodeId(target.endpoint),
        closed: closedBy != null,
        asksReceipt: acked,
      );
      if (!target.isPrevious || _closedBy(route.path.hops, target) != null) {
        reachable = true;
      }
      // An entry which had to relay does not count for disjointness: with it,
      // a later copy would get a shorter path.
      for (final hop in route.path.hops) {
        final id = _hexEncode(hop.nodeId);
        if (!keepOut.contains(id)) usedNodeIds.add(id);
      }
      if (i == 0) {
        primaryHopCount = route.selfHop ? 0 : route.path.length;
        primaryAckRequested = wantAck && lastSendAckRequested;
      }
    }
    if (sent == 0) {
      unawaited(_recoverViaRendezvous(channelId));
      throw DepositException(
        'no garlic route could be built for channel $channelId',
      );
    }
    // Protocol 24 took the ack tag of the first copy back. Another copy is
    // out, so the app still gets its timeout: an entry which blames no hop.
    if (protocol24 &&
        primaryFailed &&
        messageIdHex != null &&
        _routeFor(channelId, payload.length).acked) {
      _ackTagStore.store(
        _hexEncode(crypto.random.bytes(GarlicBuilder.sessionTagLength)),
        channelId: channelId,
        messageIdHex: messageIdHex,
        hopNodeIdsHex: const [],
      );
      primaryAckRequested = true;
    }
    ways?.handedOver();
    // Report the primary route's diagnostics regardless of send order.
    lastSendHopCount = primaryHopCount;
    lastSendViaRgb = false;
    lastSendAckRequested = primaryAckRequested;
    return reachable;
  }

  /// The node id (hex) of [target]'s host if [hops] end there.
  String? _closedBy(List<GarlicHop> hops, _CounterpartOh target) {
    final host = _hostHop(target.endpoint);
    if (host == null) return null;
    final hex = _hexEncode(host.hops.single.nodeId);
    return _hexEncode(hops.last.nodeId) == hex ? hex : null;
  }

  /// Builds a fresh Reverse Garlic Block for [channelId] (MS05) and registers
  /// its session tag, or returns null when the channel has no own OH mailbox
  /// or no eligible return hops are known (the message then travels without
  /// a reply path and the partner falls back to the forward path).
  ///
  /// The RGB is NOT registered yet — [sendMessage] may still swap it for a
  /// smaller one (see [_fitOwnRgb]); [_commitOwnRgb] registers the one that
  /// is actually sent. [closeAtHost] false builds the pre-T162 shape.
  ReverseGarlicBlock? _buildOwnRgb(
    String channelId, {
    bool closeAtHost = true,
  }) {
    final ownOh = _ownOhFor(channelId);
    if (ownOh == null) return null;

    // The mailbox host never becomes a return RELAY (mirrors the MS04
    // counterpartOhEndpoint exclusion on the forward path; excluded by
    // address AND node id, it may be known under several addresses) — it
    // closes the path instead (T162, see [_ownHostHop]).
    final ReverseGarlicBlock? rgb;
    if (protocol24) {
      rgb = _buildOwnRgb24(ownOh, closeAtHost ? _ownHostId(ownOh) : null);
    } else {
      final host = closeAtHost ? _ownHostHop(ownOh)?.hops.single : null;
      rgb = _rgbBuilder.build(
        ohId: ownOh.ohId,
        hopCount: defaultHopCount,
        excludeAddresses: _hostAddresses(ownOh.serverEndpoint),
        excludeNodeIds: {
          ?_hostNodeId(ownOh.serverEndpoint),
          if (host != null) _hexEncode(host.nodeId),
        },
        closingHop: host,
      );
    }
    if (rgb == null) {
      RpLog.info(
        'RedPandaLightClient: sendMessage() no eligible return hops known, '
        'sending without a reply path',
      );
    }
    return rgb;
  }

  /// [_buildOwnRgb] on protocol 24: every hop, the host [hostId] that closes
  /// the path included, from its key bundle and under one suite. If the path
  /// cannot be closed, it stays open and the host is not one of its hops.
  ReverseGarlicBlock? _buildOwnRgb24(OHRegistration ownOh, String? hostId) {
    HopPath? select(String? closing) => _bundleHops?.selectPath(
      count: defaultHopCount,
      closingNodeId: closing,
      excludeAddresses: _hostAddresses(ownOh.serverEndpoint),
      excludeNodeIds: {?hostId, ?_hostNodeId(ownOh.serverEndpoint)},
    );
    var path = hostId == null ? null : select(hostId);
    // the closing host alone is no reply path
    if (path == null || path.hops.length < 2) path = select(null);
    if (path == null || path.hops.isEmpty) return null;
    return _rgbBuilder.build24(
      ohId: ownOh.ohId,
      path: path,
      nowMs: _now().millisecondsSinceEpoch,
    );
  }

  /// The node id of the host of [ownOh], known from our own live connection to
  /// it (see [_ownHostHop]); on protocol 24 its key comes from its bundle.
  String? _ownHostId(OHRegistration ownOh) {
    if (!protocol24) {
      final host = _ownHostHop(ownOh);
      return host == null ? null : _hexEncode(host.hops.single.nodeId);
    }
    final endpoint = ownOh.serverEndpoint;
    final live = endpoint == null ? null : _livePeerFor(endpoint);
    return live == null || live.isDisconnected ? null : live.discoveredNodeId;
  }

  @visibleForTesting
  ReverseGarlicBlock? buildOwnRgbForTesting(String channelId) =>
      _buildOwnRgb(channelId);

  /// T162/C5 + review F2: the RGB rides inside the encrypted payload, and
  /// closing it at the host adds a hop descriptor (~58 bytes); the R-ACK
  /// return path closed at the host costs another 52 bytes of the acked
  /// budget. Neither may cost a message what it had before T162:
  ///
  /// 1. the R-ACK — a send without one is never re-sent when it is lost. The
  ///    RGB is kept host-closed only while the payload still fits the acked
  ///    budget with a return path WITHOUT the host (the return path itself
  ///    falls back to that shape first, see [_buildReturnPath]); otherwise
  ///    the pre-T162 RGB is used if that keeps the R-ACK;
  /// 2. deliverability — beyond any acked budget, the host-closed RGB, then
  ///    the pre-T162 one, then none, whichever still fits the hard budget.
  ReverseGarlicBlock? _fitOwnRgb(
    String channelId,
    ReverseGarlicBlock? rgb,
    ChannelMessage Function(ReverseGarlicBlock? rgb) messageWith,
  ) {
    if (rgb == null) return null;
    int lengthWith(ReverseGarlicBlock? r) =>
        MessageCryptoV4.minPayloadLength + messageWith(r).encode().length;
    if (_routeFor(channelId, 0).kind == _RouteKind.none) {
      return rgb; // no path at all — the send fails anyway
    }
    ReverseGarlicBlock? open;
    var openBuilt = false;
    ReverseGarlicBlock? openRgb() {
      if (!openBuilt) {
        openBuilt = true;
        final candidate = _endsAtOwnHost(channelId, rgb.hops)
            ? _buildOwnRgb(channelId, closeAtHost: false)
            : null;
        open = candidate != null && candidate.hops.length < rgb.hops.length
            ? candidate
            : null;
      }
      return open;
    }

    // Judged on the route sendMessage will actually take for that length
    // (review G1): the acked budgets of the pending RGB and of the forward
    // path differ, and the route is chosen per payload.
    final withHost = _routeFor(channelId, lengthWith(rgb));
    if (withHost.acked) return rgb;
    final shorter = openRgb();
    if (shorter != null && _routeFor(channelId, lengthWith(shorter)).acked) {
      RpLog.info(
        'RedPandaLightClient: sendMessage() attaching the pre-T162 reply '
        'path to keep the R-ACK',
      );
      return shorter;
    }
    if (withHost.kind != _RouteKind.none) return rgb;
    if (shorter != null &&
        _routeFor(channelId, lengthWith(shorter)).kind != _RouteKind.none) {
      RpLog.info(
        'RedPandaLightClient: sendMessage() payload too large for a '
        'host-closed reply path, attaching the shorter one',
      );
      return shorter;
    }
    RpLog.info(
      'RedPandaLightClient: sendMessage() payload too large to carry a reply '
      'path, sending without one',
    );
    return null;
  }

  /// The route [sendMessage] takes for a payload of [length] bytes on
  /// [channelId], and whether its R-ACK fits — one decision for both the
  /// RGB fitting ([_fitOwnRgb]) and the send (review G1):
  ///
  /// - over the pending partner RGB when the payload fits its tagged budget
  ///   — unless the R-ACK fits only on the forward path (a counterpart OH is
  ///   known, and an own OH exists to receive an R-ACK at all): then the
  ///   forward path, and the RGB stays pending for a later message;
  /// - otherwise the forward garlic path when a counterpart OH is known and
  ///   the payload fits its budget;
  /// - otherwise none.
  ///
  /// The acked budgets assume a return path of [defaultHopCount] relays
  /// WITHOUT the closing host (the shape [_buildReturnPath] falls back to)
  /// and [defaultHopCount] forward hops — conservative in small networks.
  ({_RouteKind kind, bool acked}) _routeFor(String channelId, int length) {
    final pending = _pendingRgbs[channelId];
    final block = pending != null && !pending.isExpired()
        ? _onion.blockPath(pending)
        : null;
    final rgbHops = block?.length ?? 0;
    final hasTargets =
        _channelCounterpartOhSet[channelId]?.any(
          (t) => t.ohId.length == GarlicHop.nodeIdLength,
        ) ??
        false;
    final canAck = _registeredOHs.any((oh) => oh.channelId == channelId);
    final rgbFits =
        rgbHops > 0 &&
        length <= _onion.maxPayload(rgbHops, tagged: true, suite: block?.suite);
    final rgbAcked =
        rgbFits &&
        canAck &&
        length <=
            _onion.maxAckedPayload(
              rgbHops,
              tagged: true,
              returnHopCount: defaultHopCount,
              suite: block?.suite,
            );
    final forwardFits =
        hasTargets && length <= _onion.maxPayload(defaultHopCount);
    final forwardAcked =
        forwardFits &&
        canAck &&
        length <=
            _onion.maxAckedPayload(
              defaultHopCount,
              tagged: false,
              returnHopCount: defaultHopCount,
            );
    if (rgbFits && (rgbAcked || !forwardAcked)) {
      return (kind: _RouteKind.viaRgb, acked: rgbAcked);
    }
    if (forwardFits) return (kind: _RouteKind.forward, acked: forwardAcked);
    return (kind: _RouteKind.none, acked: false);
  }

  /// Whether [hops] end at the host of the own OH of [channelId] (as known
  /// from our own handshake, see [_ownHostHop]).
  bool _endsAtOwnHost(String channelId, List<GarlicHop> hops) {
    final ownOh = _ownOhFor(channelId);
    return ownOh != null && _endsAtHostOf(ownOh, hops);
  }

  bool _endsAtHostOf(OHRegistration ownOh, List<GarlicHop> hops) {
    if (hops.isEmpty) return false;
    final hostId = _ownHostId(ownOh);
    return hostId != null && _hexEncode(hops.last.nodeId) == hostId;
  }

  /// Registers the session tag of the RGB that is actually sent.
  void _commitOwnRgb(String channelId, ReverseGarlicBlock rgb) {
    final ownOh = _ownOhFor(channelId);
    final relayCount =
        rgb.hops.length - (_endsAtOwnHost(channelId, rgb.hops) ? 1 : 0);
    if (relayCount < defaultHopCount) {
      RpLog.info(
        'RedPandaLightClient: sendMessage() reply path has only '
        '$relayCount of $defaultHopCount relay hops — reduced privacy',
      );
    }
    _sessionTagStore.store(rgb.sessionTagHex, channelId);
    _emitGarlicSession(channelId);
    if (RpLog.minLevel == LogLevel.debug) {
      RpLog.debug(
        'RedPandaLightClient: T162 rgb built channel=${channelId.substring(0, 8)} '
        'ownOh=${_hexEncode(rgb.ohId).substring(0, 8)} '
        'host=${ownOh?.serverEndpoint} hops=${_diagRoute(rgb.hops)}',
      );
    }
  }

  @visibleForTesting
  void submitForTesting(ActivePeer chosen, Uint8List packet) =>
      _submit(chosen, packet);

  @visibleForTesting
  int get outstandingAcksForTesting => _ackTagStore.outstanding;

  @visibleForTesting
  int get outstandingLookupsForTesting => _recordLookupTags.length;

  /// Runs before a packet is handed to its connection.
  @visibleForTesting
  void Function()? beforeSubmitForTesting;

  /// Builds the deliver packet and submits it. On protocol 24 a failure takes
  /// the ack tag of [returnPath] back: no hop is blamed for a packet not sent.
  Future<Uint8List> _deliverAndSubmit(
    ActivePeer submitVia, {
    required OnionPath path,
    required List<int> ohId,
    required List<int> payload,
    List<int>? sessionTag,
    OnionReturnPath? returnPath,
    void Function()? beforeSubmit,
  }) async {
    try {
      final packet = await _onion.deliver(
        path: path,
        ohId: ohId,
        payload: payload,
        sessionTag: sessionTag,
        returnPath: returnPath,
      );
      beforeSubmit?.call();
      _submit(submitVia, packet);
      return packet;
    } catch (_) {
      if (protocol24 && returnPath != null) {
        _ackTagStore.consume(_hexEncode(returnPath.ackSessionTag));
      }
      rethrow;
    }
  }

  /// Hands [packet] to [chosen]. On protocol 24 a connection renewed while the
  /// packet was built is replaced by its successor to the same node; without
  /// one, or if the connection does not take the packet, this throws. Messages
  /// and key rotations are then retried; a channel ack is dropped.
  void _submit(ActivePeer chosen, Uint8List packet) {
    beforeSubmitForTesting?.call();
    var peer = chosen;
    if (protocol24 && (!peer.canSendCommands || peer.isDisconnected)) {
      peer = _sendablePeers.firstWhere(
        (p) =>
            !p.isDisconnected && p.discoveredNodeId == chosen.discoveredNodeId,
        orElse: () => throw StateError('the connection was renewed or lost'),
      );
    }
    if (!peer.sendCommand(_cmdFlaschenpostV2, packet)) {
      throw StateError('the connection did not take the packet');
    }
  }

  /// Builds the tagged reply onion over the partner's RGB hops and hands it
  /// to the connected node (command 142). The inner message_id deduplicates
  /// re-sends. With an own OH (MS06) the innermost layer requests an R-ACK.
  Future<void> _sendViaRgb(
    ActivePeer submitVia,
    ReverseGarlicBlock rgb,
    Uint8List payload,
    String channelId, {
    String? messageIdHex,
    AttemptWays? ways,
  }) async {
    final over = _onion.blockPath(rgb)!;
    final targetHost = _channelCounterpartOhSet[channelId]
        ?.where((t) => _hexEncode(t.ohId) == _hexEncode(rgb.ohId))
        .firstOrNull
        ?.endpoint;
    final returnPath = messageIdHex != null
        ? _buildReturnPath(
            channelId,
            submitVia,
            messageIdHex: messageIdHex,
            forward: over,
            targetOhId: rgb.ohId,
            targetHost: targetHost,
            payloadLength: payload.length,
            tagged: true,
            way: ways == null ? null : (attempt: ways, index: 0),
          )
        : null;
    final packet = await _deliverAndSubmit(
      submitVia,
      path: over,
      ohId: rgb.ohId,
      payload: payload,
      sessionTag: rgb.sessionTag,
      returnPath: returnPath,
    );
    ways
      ?..addReply(
        entryId: submitVia.discoveredNodeId,
        hopIds: [for (final hop in over.hops) _hexEncode(hop.nodeId)],
        mailboxId: _hexEncode(rgb.ohId),
        hostId: _hostNodeId(targetHost),
        ownLength: defaultHopCount,
        asksReceipt: returnPath != null,
      )
      ..handedOver();
    _diagSendAttempt(
      kind: 'rgb-reply',
      submitVia: submitVia,
      hops: rgb.hops,
      targetOhId: rgb.ohId,
      packet: packet,
      channelId: channelId,
      messageIdHex: messageIdHex,
      returnPath: returnPath,
      sessionTagHex: rgb.sessionTagHex,
    );
    _diagSend(
      'rgb-reply',
      channelId: channelId,
      hops: rgb.hops,
      ohId: rgb.ohId,
      messageIdHex: messageIdHex,
      returnPath: returnPath,
    );
    lastSendHopCount = rgb.hops.length;
    lastSendViaRgb = true;
    lastSendAckRequested = returnPath != null;
    RpLog.debug(
      'RedPandaLightClient: sendMessage() submitted a tagged reverse-garlic '
      'reply over ${rgb.hops.length} hops for channel $channelId'
      '${returnPath != null ? ' (R-ACK requested)' : ''}',
    );
  }

  /// Builds the MS06 return-path block for an outgoing message when this
  /// channel has an own OH mailbox to receive the R-ACK, registers the ack
  /// tag, and returns it — or null when no own OH exists, no messageId is
  /// tracked, or the payload would no longer fit the acked budget (the send
  /// then degrades to the un-acked pre-MS06 format).
  OnionReturnPath? _buildReturnPath(
    String channelId,
    ActivePeer submitVia, {
    required String messageIdHex,
    required OnionPath forward,
    // The mailbox the message goes to (T234).
    List<int>? targetOhId,
    // Its host's address, if known (T239).
    String? targetHost,
    required int payloadLength,
    required bool tagged,
    String? memberIdHex,
    bool isRotation = false,
    String? forwardClosingHostHex,
    Set<String> keepOut = const {},
    WayRef? way,
  }) {
    // The receipt of copy i goes to own mailbox i: each route shows another
    // pair, and one dead mailbox does not swallow them all.
    final ownOh = _ownOhFor(channelId, copy: way?.index ?? 0);
    if (ownOh == null) return null;

    // Return hops: same selector and exclusions as the RGB (the ack OH host
    // never relays its own acks; the submit node sees us directly). Like the
    // RGB, the path is closed by the ack OH host itself (T162).
    final closed = _closeAtOwnHost(
      _onion.selectPath(
        count: defaultHopCount,
        closingNodeId: _ownHostId(ownOh),
        excludeAddresses: {
          ..._hostAddresses(ownOh.serverEndpoint),
          submitVia.address,
        },
        excludeNodeIds: {
          ?submitVia.discoveredNodeId,
          ?_hostNodeId(ownOh.serverEndpoint),
        },
        preferWithout: keepOut,
      ),
      ownOh,
    );
    bool fits(OnionPath back) =>
        payloadLength <=
        _onion.maxAckedPayload(
          forward.length,
          tagged: tagged,
          returnHopCount: back.length,
          suite: forward.suite,
          returnSuite: back.suite,
        );
    // T162 review F2: the closing host costs a hop descriptor of the acked
    // budget — rather drop the host than the R-ACK (a lost unacked send is
    // never re-sent).
    OnionPath withoutLast() =>
        closed.withHops(closed.hops.sublist(0, closed.length - 1));
    OnionPath back;
    if (fits(closed)) {
      back = closed;
    } else if (_endsAtHostOf(ownOh, closed.hops) && fits(withoutLast())) {
      RpLog.info(
        'RedPandaLightClient: sendMessage() payload of $payloadLength bytes '
        'too large for a host-closed return path, using the shorter one',
      );
      back = withoutLast();
    } else {
      RpLog.info(
        'RedPandaLightClient: sendMessage() payload of $payloadLength bytes '
        'exceeds the acked budget — sending without an R-ACK request',
      );
      return null;
    }

    back = _startingElsewhere(
      back,
      ownOh,
      exit: _hexEncode(forward.hops.last.nodeId),
      // Without a connection to the host, what is known about its address:
      // good enough for keeping a node off the first place.
      depositor:
          _hostNodeId(targetHost) ??
          (targetHost == null ? null : _knownNodeId(targetHost)),
    );

    final ackTag = crypto.random.bytes(GarlicBuilder.sessionTagLength);
    final ackTagHex = _hexEncode(ackTag);
    final result = _onion.returnPath(
      ackOhId: ownOh.ohId,
      ackSessionTag: ackTag,
      path: back,
    );
    _ackTagStore.store(
      ackTagHex,
      channelId: channelId,
      messageIdHex: messageIdHex,
      hopNodeIdsHex: [
        ..._scoredHopIds(forward.hops, closingHostHex: forwardClosingHostHex),
        ..._scoredHopIds(
          back.hops,
          closingHostHex: switch (_ownHostHop(ownOh)) {
            final host? => _hexEncode(host.hops.single.nodeId),
            null => null,
          },
        ),
      ],
      memberIdHex: memberIdHex,
      isRotation: isRotation,
      targetOhIdHex: targetOhId == null ? null : _hexEncode(targetOhId),
      way: way,
    );
    return result;
  }

  /// Picks up to [defaultHopCount] garlic relay hops for [channelId],
  /// excluding the node the packet is submitted through (anti-correlation:
  /// it sees the sender directly) and the destination OH endpoint.
  OnionPath _selectGarlicPath(
    String channelId,
    ActivePeer submitVia, {
    // T160/P6: a node to keep off this route entirely (yesterday's rendezvous
    // lookup avoids the node that executed today's).
    String? avoidExitNodeId,
  }) {
    final ohEndpoint = _channelCounterpartOhEndpoints[channelId];
    return _onion.selectPath(
      count: defaultHopCount,
      excludeAddresses: {submitVia.address, ..._hostAddresses(ohEndpoint)},
      excludeNodeIds: {
        // The submission node and the OH host may be known in the peer list
        // under a different address (e.g. seed alias) — exclude by identity too.
        ?submitVia.discoveredNodeId,
        ?_hostNodeId(ohEndpoint),
        ?avoidExitNodeId,
      },
    );
  }

  /// Builds the layered Flaschenpost v2 packet and hands it to the connected
  /// node (command 142), which routes it to the first hop by KademliaId.
  ///
  /// With an own OH mailbox (MS06) the innermost layer is CMD_DELIVER_ACKED
  /// carrying a return path — the depositing node confirms with an R-ACK.
  /// Without one the send stays fire-and-forget; a re-send is deduplicated
  /// at the receiver via the inner message_id either way.
  ///
  /// [targetHost] is the address of the target mailbox's host, if known.
  ///
  /// The `diag*` parameters only feed the T180 `send.attempt` event:
  /// [diagMessageIdHex] names the message even when no R-ACK is requested
  /// (redundant fan-out copies, self-hop loopbacks).
  ///
  /// Returns whether an R-ACK was asked for.
  Future<bool> _sendViaGarlic(
    ActivePeer submitVia,
    OnionPath path,
    List<int> counterpartOhId,
    Uint8List payload,
    String channelId, {
    String? messageIdHex,
    String diagKind = 'forward',
    String? diagMessageIdHex,
    String? targetHost,
    int? diagRouteIndex,
    // T234: the counterpart's host, when it closes the forward path.
    String? closingHostHex,
    // See [_garlicRoute], for the return path.
    Set<String> keepOut = const {},
    WayRef? way,
  }) async {
    if (payload.length > _onion.maxPayload(path.length, suite: path.suite)) {
      // The fixed 2048-byte packet cannot carry this payload over the
      // selected path — re-sending the same content can never succeed.
      RpLog.info(
        'RedPandaLightClient: sendMessage() payload of ${payload.length} '
        'bytes exceeds the garlic budget of '
        '${_onion.maxPayload(path.length, suite: path.suite)} bytes',
      );
      throw DepositException(DepositStatus.badRequest);
    }

    if (path.length < defaultHopCount) {
      RpLog.info(
        'RedPandaLightClient: sendMessage() only ${path.length} of '
        '$defaultHopCount garlic hops available — reduced privacy',
      );
    }

    final returnPath = messageIdHex != null
        ? _buildReturnPath(
            channelId,
            submitVia,
            messageIdHex: messageIdHex,
            forward: path,
            targetOhId: counterpartOhId,
            targetHost: targetHost,
            payloadLength: payload.length,
            tagged: false,
            forwardClosingHostHex: closingHostHex,
            keepOut: keepOut,
            way: way,
          )
        : null;
    final packet = await _deliverAndSubmit(
      submitVia,
      path: path,
      ohId: counterpartOhId,
      payload: payload,
      returnPath: returnPath,
    );
    _diagSendAttempt(
      kind: diagKind,
      submitVia: submitVia,
      hops: path.hops,
      targetOhId: counterpartOhId,
      packet: packet,
      channelId: channelId,
      messageIdHex: diagMessageIdHex ?? messageIdHex,
      targetHost: targetHost,
      routeIndex: diagRouteIndex,
      returnPath: returnPath,
    );
    _diagSend(
      'forward',
      channelId: channelId,
      hops: path.hops,
      ohId: counterpartOhId,
      messageIdHex: messageIdHex,
      returnPath: returnPath,
    );
    lastSendHopCount = path.length;
    lastSendAckRequested = returnPath != null;
    RpLog.debug(
      'RedPandaLightClient: sendMessage() submitted a ${packet.length}-byte '
      'flaschenpost v2 over ${path.length} hops for channel $channelId'
      '${returnPath != null ? ' (R-ACK requested)' : ''}',
    );
    return returnPath != null;
  }

  @override
  Future<OHRegistration> registerOutboundHandle({
    String? channelId,
    Set<String> excludeEndpoints = const {},
    // T180 diagnostics only: why this mailbox is registered — `new`,
    // `redundancy` (top-up to k mailboxes) or `failover`.
    String diagPurpose = 'new',
    // T234: node ids not to ask, and the mailbox this one takes over from.
    Set<String> excludeNodeIds = const {},
    OHRegistration? replaces,
    // Receives the id of the node if it answers with anything but OK.
    Set<String>? refusedNodes,
    // If set, [replaces] stays unless the new mailbox got an OK answer (no
    // answer throws) and this still returns true after it.
    bool Function()? takeOverIf,
  }) async {
    final unregistrations = _unregistrations[channelId];
    final keypair = await OHKeypair.generate();
    final ohId = OHRegistration.idFor(
      keypair.publicKeyBytes,
      protocol24: protocol24,
    );

    final now = DateTime.now();
    final expiresAt = now.add(const Duration(days: 7));

    // Send to best active peer. A failover registration (T21) excludes the
    // dead host so the replacement mailbox lands on a different node. The
    // request names the node it is sent to (T234), so its id must be known.
    final candidates = _sendablePeers.where(
      (p) =>
          !excludeEndpoints.contains(p.address) &&
          _nodeIdOf(p) != null &&
          (!_mailboxRequests.signsForNode || p.identity != null) &&
          !excludeNodeIds.contains(p.discoveredNodeId),
    );
    final refusing = _nodesRefusingSince(_now().subtract(_refusalPause));
    var activePeer =
        candidates
            .where((p) => !refusing.contains(p.discoveredNodeId))
            .firstOrNull ??
        candidates.firstOrNull;
    // T163 review C: protect the target from rotation until the handle is in
    // [_registeredOHs] (or the registration failed).
    final target = activePeer?.address;
    if (target != null) {
      _registrationsInFlight.update(target, (n) => n + 1, ifAbsent: () => 1);
    }
    // T180 diagnostics: what came of this registration.
    var diagResult = 'no_peer';
    try {
      var expiresAtMs = expiresAt.millisecondsSinceEpoch;
      RegisterOhRequest? request;
      if (activePeer != null) {
        final host = activePeer.identity;
        request = await _buildRegisterRequest(
          ohId,
          keypair,
          now,
          expiresAt,
          nodeId: _nodeIdOf(activePeer)!,
          host: host,
        );
        // Lost while signing: as without a connection.
        if (!_stillSendable(activePeer, host)) activePeer = null;
      }
      if (activePeer != null) {
        final peer = activePeer;
        final buffer = request!.writeToBuffer();
        RpLog.debug(
          'RedPandaLightClient: registerOutboundHandle() serialized ${buffer.length} bytes',
        );

        // Await the RegisterOhResponse (command 151). Any status but OK means
        // there is no mailbox: RATE_LIMIT (MS02b: max 5 registrations/min per
        // connection) and every other rejection surface as typed errors. On
        // timeout, keep the legacy optimistic behavior (the handle is returned
        // and renewed/confirmed later).
        final responses = _responsesOf(activePeer).registers;
        final completer = responses.register();
        activePeer.sendCommand(
          _cmdOutboundRegisterOhReq,
          Uint8List.fromList(buffer),
        );

        List<int>? responseBytes;
        try {
          responseBytes = await completer.future.timeout(ohResponseTimeout);
        } on TimeoutException {
          unawaited(_forceReconnect(peer, 'registration'));
          diagResult = 'no_response';
          final id = activePeer.discoveredNodeId;
          if (id != null) refusedNodes?.add(id);
          if (takeOverIf != null) {
            if (id != null) _nodeRefusedAt[id] = _now();
            throw RegistrationRejectedException('no response');
          }
          RpLog.info(
            'RedPandaLightClient: registerOutboundHandle() no response within 10s, '
            'returning unconfirmed registration',
          );
        }

        if (responseBytes != null) {
          final RegisterOhResponse response;
          try {
            response = RegisterOhResponse.fromBuffer(responseBytes);
          } catch (_) {
            final id = activePeer.discoveredNodeId;
            if (id != null) refusedNodes?.add(id);
            diagResult = 'unreadable_answer';
            throw RegistrationRejectedException('unreadable answer');
          }
          _noteNodeAnswer(activePeer, response.status);
          if (response.status != Status.OK) {
            final id = activePeer.discoveredNodeId;
            if (id != null) refusedNodes?.add(id);
          }
          if (response.status == Status.RATE_LIMIT) {
            RpLog.info(
              'RedPandaLightClient: registerOutboundHandle() rate-limited',
            );
            diagResult = 'rate_limited';
            throw RateLimitException();
          }
          if (response.status != Status.OK) {
            diagResult = 'status ${response.status}';
            RpLog.info(
              'RedPandaLightClient: registerOutboundHandle() non-OK status: '
              '${response.status}',
            );
            throw RegistrationRejectedException(response.status.name);
          }
          diagResult = 'ok';
          expiresAtMs = _grantedExpiry(response, expiresAtMs);
        }
      } else {
        RpLog.info(
          'RedPandaLightClient: registerOutboundHandle() no active peer available',
        );
      }

      final registration = OHRegistration(
        ohId: ohId.toList(),
        keypair: keypair,
        expiresAtMs: expiresAtMs,
        channelId: channelId,
        serverEndpoint: activePeer?.address,
      );

      // The group this mailbox was for is gone: without a server endpoint
      // the caller does not keep it.
      if (_unregistrations[channelId] != unregistrations) {
        diagResult = 'obsolete';
        return OHRegistration(
          ohId: registration.ohId,
          keypair: keypair,
          expiresAtMs: expiresAtMs,
          channelId: channelId,
        );
      }

      // T234: the awaits above may have changed what is to be replaced.
      if (takeOverIf != null &&
          (activePeer == null ||
              _disconnected ||
              !_registeredOHs.contains(replaces) ||
              !takeOverIf())) {
        diagResult = 'obsolete';
        return registration;
      }

      _registeredOHs.add(registration);
      if (replaces != null && activePeer != null) {
        _registeredOHs.remove(replaces);
      }
      _startPolling();
      // T44: a freshly registered mailbox is a new own-OH — publish/refresh the
      // rendezvous record so peers can discover us over the DHT (idempotent:
      // only republishes when the own-OH set actually changed). Gated on relay
      // availability so it schedules ZERO work on a single-node network, keeping
      // the fragile OH-registration/first-delivery window free of any churn.
      //
      // T234: a mailbox the client registers on its own reaches the app layer
      // (which stores its key) BEFORE the record naming it is published.
      // `new` is the app's own call: it stores the result itself, and only
      // there the creator's first publish may skip the read (T160).
      if (channelId != null) {
        if (diagPurpose != 'new') {
          if (activePeer != null) _emitOwnOhSet(channelId);
        } else if (_hasRendezvousRelays) {
          unawaited(
            _publishRendezvousIfChanged(channelId, freshRegistration: true),
          );
        }
      }
      if (takeOverIf != null && replaces != null && _isExpired(replaces)) {
        _fetchFailureCounts.remove(_hexEncode(replaces.ohId));
        RpLog.info(
          'RedPandaLightClient: replaced the expired mailbox '
          '${_hexEncode(replaces.ohId)}',
        );
        _emitState(
          OwnOhRemovedUpdate(ohId: replaces.ohId, channelId: channelId),
        );
      }
      // T27: a freshly registered handle means a brand-new channel — the
      // partner's first message is expected shortly, so poll fast right away
      // (fixes the ~30 s first-message latency after a channel join).
      _notePollActivity();
      // T38: subscribe the new handle for real-time Notify.
      _enqueueSubscribe(registration);

      return registration;
    } catch (e) {
      if (e is! RateLimitException && e is! RegistrationRejectedException) {
        diagResult = 'error: $e';
      }
      rethrow;
    } finally {
      RpDiag.emit(DiagEvt.ohRegister, {
        DiagKey.result: diagResult,
        DiagKey.host: target,
        DiagKey.mailbox: RpDiag.enabled ? _hexEncode(ohId) : null,
        DiagKey.channel: channelId,
        DiagKey.purpose: diagPurpose,
      });
      if (target != null) {
        final left = (_registrationsInFlight[target] ?? 1) - 1;
        if (left <= 0) {
          _registrationsInFlight.remove(target);
        } else {
          _registrationsInFlight[target] = left;
        }
      }
    }
  }

  /// The lifetime of a confirmed registration, never longer than asked for.
  /// The node may shorten it; a time that is not in the future is not taken
  /// over, the requested one counts then (T234).
  static int _grantedExpiry(RegisterOhResponse response, int requestedMs) {
    final granted = response.expiresAtMs.toInt();
    return granted > DateTime.now().millisecondsSinceEpoch
        ? min(granted, requestedMs)
        : requestedMs;
  }

  /// A signed RegisterOhRequest for the node [nodeId] with the fingerprint
  /// [host].
  Future<RegisterOhRequest> _buildRegisterRequest(
    List<int> ohId,
    OHKeypair keypair,
    DateTime now,
    DateTime expiresAt, {
    required List<int> nodeId,
    required Fingerprint? host,
  }) {
    final random = Random.secure();
    final nonce = Uint8List.fromList(
      List<int>.generate(16, (_) => random.nextInt(256)),
    );
    return _mailboxRequests.register(
      ohId,
      keypair,
      now,
      expiresAt,
      nonce,
      nodeId: nodeId,
      host: host,
    );
  }

  late final MailboxRequests _mailboxRequests = protocol24
      ? MailboxRequestsV24()
      : const MailboxRequestsV23();

  /// [_peerForHandle] for a mailbox request: a request signed for one node
  /// needs the identity of the peer.
  ActivePeer? _mailboxPeer(OHRegistration oh, String what) {
    final peer = _peerForHandle(oh, what);
    if (_mailboxRequests.signsForNode && peer?.identity == null) return null;
    return peer;
  }

  /// Whether a request signed for [host] can still go to [peer].
  bool _stillSendable(ActivePeer peer, Fingerprint? host) =>
      !_mailboxRequests.signsForNode ||
      (peer.canSendCommands && peer.identity == host);

  /// The node id of [peer] from its own handshake, or null.
  Uint8List? _nodeIdOf(ActivePeer peer) {
    final hex = peer.discoveredNodeId;
    if (hex == null || hex.length != GarlicHop.nodeIdLength * 2) return null;
    return Uint8List.fromList(_hexDecode(hex));
  }

  /// Peers that may carry payload commands: connected with transport
  /// encryption active ([ActivePeer.canSendCommands], T156/TD273).
  ///
  /// EVERY peer selection that ends in [ActivePeer.sendCommand] goes through
  /// this (or checks [ActivePeer.canSendCommands] on a specific peer).
  /// The peer counts and connection status use it too. Only connection
  /// management (backoff, rotation) and diagnostics use
  /// [ActivePeer.isHandshakeVerified] — it flips at the plaintext magic,
  /// before the codec exists, and a command sent then is plaintext the node
  /// drops the connection over.
  Iterable<ActivePeer> get _sendablePeers =>
      _peers.values.where((p) => p.canSendCommands);

  /// The connected peer hosting [oh]'s mailbox.
  ///
  /// OH state (mailbox, cursor, expiry) lives ONLY on the node the handle
  /// was registered with — fetch/ack/renew against any other node returns
  /// NOT_FOUND (observed in the field: after a reconnect the peer map
  /// order changed and every mailbox check silently asked the wrong node).
  /// When the host is currently not connected, a connection attempt is
  /// kicked off and null is returned — the caller skips this cycle and the
  /// next one reaches the host. Registrations without a recorded endpoint
  /// (never talked to a node) fall back to the first sendable peer.
  ActivePeer? _peerForHandle(OHRegistration oh, String what) {
    final endpoint = oh.serverEndpoint;
    if (endpoint == null) return _sendablePeers.firstOrNull;
    final candidate = _livePeerFor(endpoint);
    final host = candidate != null && candidate.canSendCommands
        ? candidate
        : null;
    if (host == null) {
      RpLog.info(
        'RedPandaLightClient: $what: host node $endpoint not connected — '
        'requesting a connection',
      );
      unawaited(addPeer(endpoint));
    }
    return host;
  }

  /// OHs currently being re-registered after a NOT_FOUND fetch, by hex id.
  final Set<String> _reregisteringOhs = {};

  /// Recreates [oh] on its host node after the node answered NOT_FOUND.
  ///
  /// The host no longer knows the handle (registration expired server-side —
  /// e.g. renewals went to the wrong node before the host-node fix, or the
  /// node lost its store) while the LOCAL expiry can still be days away, so
  /// the regular renewal timer would never act and the mailbox would stay
  /// dead until the local expiry. Re-registering with the same id and
  /// keypair recreates the mailbox. The fetch cursor restarts at 0: a fresh
  /// mailbox numbers its items from 1 again, so keeping the old cursor
  /// would silently swallow all new mail.
  Future<void> reregisterLostHandle(OHRegistration oh) async {
    // T234: a mailbox of an earlier app version is never registered again; the fetch
    // answers decide when it goes ([_noteEarlierRefused]).
    if (!oh.isDerived || _givenUp[oh] == true) return;
    final key = _hexEncode(oh.ohId);
    // Once per [_refusalPause], whatever comes of it.
    final last = _reregisteredAt[key];
    if (_isWithin(last, _refusalPause)) return;
    if (!_reregisteringOhs.add(key)) return;
    _reregisteredAt[key] = _now();
    try {
      if (oh.lastCursor != 0) {
        oh.lastCursor = 0;
        // Persist the reset immediately — even when the re-registration
        // below cannot reach the host yet, a restored stale cursor after an
        // app restart must not swallow the recreated mailbox's items.
        _emitState(
          OhMailboxUpdate(
            ohId: oh.ohId,
            channelId: oh.channelId,
            lastCursor: 0,
            expiresAtMs: oh.expiresAtMs,
          ),
        );
      }
      final renewed = await renewOutboundHandle(oh);
      RpLog.info(
        'RedPandaLightClient: re-registered lost handle $key '
        '(confirmed: $renewed)',
      );
    } catch (e) {
      RpLog.info(
        'RedPandaLightClient: re-registration of lost handle $key failed: $e',
      );
    } finally {
      _reregisteringOhs.remove(key);
    }
  }

  /// Gives up an own mailbox and tells the app layer.
  void _dropOwnHandle(OHRegistration oh, String why) {
    if (!_registeredOHs.remove(oh)) return;
    _fetchFailureCounts.remove(_hexEncode(oh.ohId));
    RpLog.info(
      'RedPandaLightClient: dropping the mailbox '
      '${_hexEncode(oh.ohId)} ($why)',
    );
    _emitState(OwnOhRemovedUpdate(ohId: oh.ohId, channelId: oh.channelId));
  }

  /// Counts a refusal of the derived mailbox [oh] by its host (fetch or
  /// renewal); at the failover threshold the channel moves to a new mailbox —
  /// at most once per [_refusalPause] for the whole client, so that nodes
  /// refusing everything cause no more than one registration in that time.
  void _noteRefused(OHRegistration oh, Status status, Map<String, int> counts) {
    if (status != Status.INVALID_SIGNATURE && status != Status.OH_ID_MISMATCH) {
      return;
    }
    final key = _hexEncode(oh.ohId);
    final count = (counts[key] ?? 0) + 1;
    counts[key] = count;
    if (count < failoverFetchFailureThreshold) return;
    final last = _lastRefusalFailover;
    if (_isWithin(last, _refusalPause)) return;
    if (!_canFailOver(oh)) return;
    _lastRefusalFailover = _now();
    _startFailover(oh, 'refused: ${status.name}', count);
  }

  static const Duration _refusalPause = Duration(minutes: 1);

  /// Whether [time] lies less than [pause] back. A time in the future (the
  /// clock was set back) does not count.
  bool _isWithin(DateTime? time, Duration pause) {
    if (time == null) return false;
    final ago = _now().difference(time);
    return !ago.isNegative && ago < pause;
  }

  /// Refusals in a row per derived mailbox, fetches and renewals apart: a
  /// fetch that works says nothing about the renewal.
  final Map<String, int> _refusalCounts = {};
  final Map<String, int> _renewalRefusalCounts = {};
  final Map<String, DateTime> _reregisteredAt = {};
  DateTime? _lastRefusalFailover;

  /// Channels whose last failover found its replacement refused, and when.
  final Map<String, DateTime> _failoverRefusedAt = {};

  /// Channel → failovers put off because the free node was only pausing.
  final Map<String, int> _failoversPutOff = {};
  static const int _maxFailoversPutOff = 5;

  /// Node id (hex) → when it last answered a registration with anything but
  /// OK, or left one unanswered that needed an answer. Other nodes are asked
  /// first for a while.
  final Map<String, DateTime> _nodeRefusedAt = {};

  void _noteNodeAnswer(ActivePeer peer, Status status) {
    _noteClockAnswer(status);
    final nodeId = peer.discoveredNodeId;
    if (nodeId == null) return;
    if (status == Status.OK) {
      _nodeRefusedAt.remove(nodeId);
    } else {
      _nodeRefusedAt[nodeId] = _now();
    }
  }

  Set<String> _nodesRefusingSince(DateTime since) => {
    for (final entry in _nodeRefusedAt.entries)
      if (!entry.value.isBefore(since) && !entry.value.isAfter(_now()))
        entry.key,
  };

  /// Whether the last node that said anything about the time of a signed
  /// request refused it.
  bool _clockRefused = false;

  void _noteClockAnswer(Status status) {
    if (status == Status.INVALID_TIMESTAMP) _clockRefused = true;
    if (status == Status.OK) _clockRefused = false;
  }

  /// Mailboxes of an earlier app version: the last refusal and how often in a row. One
  /// answer alone never removes one — it goes with its content.
  final Map<String, (Status, int)> _earlierRefusals = {};

  void _noteEarlierRefused(OHRegistration oh, Status status) {
    final key = _hexEncode(oh.ohId);
    if (status != Status.NOT_FOUND && status != Status.INVALID_SIGNATURE) {
      _earlierRefusals.remove(key);
      return;
    }
    final last = _earlierRefusals[key];
    final count = last != null && last.$1 == status ? last.$2 + 1 : 1;
    if (count < failoverFetchFailureThreshold) {
      _earlierRefusals[key] = (status, count);
      return;
    }
    _earlierRefusals.remove(key);
    _dropOwnHandle(oh, status.name);
  }

  /// Counts a host-unreachable fetch failure for [oh] and, at the threshold,
  /// kicks off the OH failover (T21).
  ///
  /// Counted only while an ALTERNATIVE verified node is connected: a dead
  /// host is only provably dead when the rest of the network is reachable —
  /// otherwise this is a local outage (airplane mode, no WiFi) and moving
  /// the mailbox would not help anyone.
  ///
  /// [reason] (why the fetch failed) is diagnostics only (T180).
  void _noteHostUnreachable(OHRegistration oh, String reason) {
    if (_givenUp[oh] == true) return;
    _noteSilent(oh);
    // T234: moving an earlier mailbox would drop it with its content.
    if (!oh.isDerived) return;
    final hostAddresses = _hostAddresses(oh.serverEndpoint);
    final hasAlternative = _sendablePeers.any(
      (p) => !hostAddresses.contains(p.address),
    );
    if (!hasAlternative) return;
    final key = _hexEncode(oh.ohId);
    final count = (_fetchFailureCounts[key] ?? 0) + 1;
    _fetchFailureCounts[key] = count;
    if (RpDiag.enabled) {
      RpDiag.emit(DiagEvt.ohUnreachable, {
        DiagKey.mailbox: key,
        DiagKey.channel: oh.channelId,
        DiagKey.host: oh.serverEndpoint,
        DiagKey.reason: reason,
        DiagKey.failCount: count,
        DiagKey.threshold: failoverFetchFailureThreshold,
        ..._diagHostConditions(oh.serverEndpoint),
      });
    }
    if (count < failoverFetchFailureThreshold) return;
    if (!_canFailOver(oh)) return;
    _startFailover(oh, reason, count, unanswered: true);
  }

  bool _canFailOver(OHRegistration oh) {
    final channelId = oh.channelId;
    if (channelId == null) return false;
    if (_failoversInProgress.contains(channelId)) return false;
    return _isFailoverPossible(oh, channelId);
  }

  /// [_canFailOver] apart from the running failover.
  bool _isFailoverPossible(OHRegistration oh, String channelId) {
    // Group mailboxes (MS08) have no 1:1 ratchet to announce over — out of
    // scope for T21.
    if (_groups.containsKey(channelId)) return false;
    // While mailboxes are still being restored the own set is incomplete.
    if (_restorePending || !_registeredOHs.contains(oh)) return false;
    if (_isWithin(_failoverRefusedAt[channelId], _refusalPause)) return false;
    // Without a forward path to the partner the new mailbox could never be
    // announced — the failover would strand the channel on a handle the
    // partner does not know.
    final counterpartOhId = _channelCounterpartOhIds[channelId];
    if (counterpartOhId == null ||
        counterpartOhId.length != GarlicHop.nodeIdLength) {
      return false;
    }
    return _ratchetSessions[channelId] != null;
  }

  void _startFailover(
    OHRegistration oh,
    String reason,
    int count, {
    bool unanswered = false,
  }) {
    unawaited(
      _failoverOwnHandle(
        oh,
        unanswered: unanswered,
        diagReason: reason,
        diagFailCount: count,
      ).catchError((Object e) {
        RpLog.info(
          'RedPandaLightClient: OH failover for channel ${oh.channelId} '
          'failed: $e',
        );
      }),
    );
  }

  /// Moves the channel of [oldOh] to a fresh mailbox on a reachable node
  /// (T21): registers a NEW handle (new id + keypair) on a node other than
  /// the dead host, retires the old handle, publishes the replacement via
  /// an [OwnOhSetUpdate] and queues the in-band `oh_update` announce. Without
  /// an OK for the new registration the old handle stays.
  ///
  /// Messages already deposited in the dead mailbox are not lost silently:
  /// the partner's unacknowledged sends re-queue on R-ACK timeout and are
  /// re-sent — to the new mailbox once the announce arrived.
  ///
  /// [diagReason] / [diagFailCount] only feed the T180 `oh.failover start`
  /// event, emitted here after the re-entry guard so that every `start` is
  /// followed by exactly one `done`.
  Future<void> _failoverOwnHandle(
    OHRegistration oldOh, {
    // Started because of unanswered fetches: an answered one calls it off.
    bool unanswered = false,
    String? diagReason,
    int? diagFailCount,
  }) async {
    final channelId = oldOh.channelId;
    if (channelId == null) return;
    if (!_failoversInProgress.add(channelId)) return;
    final removals = _unregistrations[channelId];
    if (RpDiag.enabled) {
      RpDiag.emit(DiagEvt.ohFailover, {
        DiagKey.phase: 'start',
        DiagKey.mailbox: _hexEncode(oldOh.ohId),
        DiagKey.channel: channelId,
        DiagKey.from: oldOh.serverEndpoint,
        DiagKey.reason: diagReason,
        DiagKey.failCount: diagFailCount,
        DiagKey.threshold: failoverFetchFailureThreshold,
        DiagKey.peers: _sendablePeers.length,
        ..._diagHostConditions(oldOh.serverEndpoint),
      });
    }
    // T180 diagnostics: how the failover ended.
    var diagResult = 'error';
    OHRegistration? diagReplacement;
    bool stillWanted() =>
        !unanswered ||
        (_fetchFailureCounts[_hexEncode(oldOh.ohId)] ?? 0) >=
            failoverFetchFailureThreshold;
    final before = _failoverTurn;
    final turn = Completer<void>();
    _failoverTurn = turn.future;
    try {
      await before;
      if (_disconnected ||
          !_isFailoverPossible(oldOh, channelId) ||
          !stillWanted()) {
        diagResult = 'obsolete';
        return;
      }
      final hostAddresses = _hostAddresses(oldOh.serverEndpoint);
      OHRegistration? replacement;
      var refused = false;
      var putOff = false;
      final refusedNodes = <String>{};
      // A node that refuses or does not answer is passed over for the next one.
      while (replacement == null && _unregistrations[channelId] == removals) {
        final refusing = {
          ..._nodesRefusingSince(_now().subtract(_refusalPause)),
          ...refusedNodes,
        };
        bool hasCandidate(Set<String> addresses, Set<String> nodeIds) =>
            _sendablePeers.any(
              (p) =>
                  !addresses.contains(p.address) &&
                  _nodeIdOf(p) != null &&
                  !nodeIds.contains(p.discoveredNodeId),
            );
        // Nodes without a mailbox of this channel first, the others only when
        // no such node is connected, or it was waited for often enough.
        final others = _registeredOHs.where(
          (oh) =>
              oh.channelId == channelId &&
              oh.isDerived &&
              !identical(oh, oldOh),
        );
        var addresses = {
          ...hostAddresses,
          for (final oh in others) ..._hostAddresses(oh.serverEndpoint),
        };
        final occupied = {
          for (final oh in others) ?_hostNodeId(oh.serverEndpoint),
        };
        var nodeIds = {...refusing, ...occupied};
        if (!hasCandidate(addresses, nodeIds)) {
          final waited = _failoversPutOff[channelId] ?? 0;
          // A free node that refused or did not answer lately counts even
          // while it is away, e.g. being redialed.
          final pausing = refusing.difference(occupied)
            ..remove(_hostNodeId(oldOh.serverEndpoint));
          if (waited < _maxFailoversPutOff &&
              (hasCandidate(addresses, occupied) || pausing.isNotEmpty)) {
            _failoversPutOff[channelId] = waited + 1;
            putOff = true;
            break;
          }
          addresses = hostAddresses;
          nodeIds = refusing;
          if (!hasCandidate(addresses, nodeIds)) break;
        }
        try {
          replacement = await registerOutboundHandle(
            channelId: channelId,
            excludeEndpoints: addresses,
            excludeNodeIds: nodeIds,
            replaces: oldOh,
            diagPurpose: 'failover',
            refusedNodes: refusedNodes,
            takeOverIf: stillWanted,
          );
        } on RateLimitException {
          RpLog.info(
            'RedPandaLightClient: OH failover for channel $channelId '
            'rate-limited',
          );
          diagResult = 'rate_limited';
          refused = true;
        } on RegistrationRejectedException catch (e) {
          RpLog.info(
            'RedPandaLightClient: OH failover for channel $channelId '
            'refused ($e)',
          );
          diagResult = 'rejected';
          refused = true;
        }
      }
      if (_unregistrations[channelId] != removals) {
        diagResult = 'obsolete';
        return;
      }
      if (replacement == null || !_registeredOHs.contains(replacement)) {
        // Nothing took over — the old mailbox stays, and so does its failure
        // count, so a later failing fetch retries the failover.
        if (refused || putOff) _failoverRefusedAt[channelId] = _now();
        if (putOff && !refused) {
          diagResult = 'put_off';
        } else if (!refused) {
          diagResult = replacement == null ? 'no_node' : 'obsolete';
        }
        return;
      }
      turn.complete(); // the announce does not hold up the next one

      diagResult = 'moved';
      diagReplacement = replacement;
      _failoversPutOff.remove(channelId);
      _fetchFailureCounts.remove(_hexEncode(oldOh.ohId));
      RpLog.info(
        'RedPandaLightClient: OH failover for channel $channelId — mailbox '
        'moved from ${oldOh.serverEndpoint} to ${replacement.serverEndpoint}',
      );

      // T42: announce the FULL current own-OH set (JSON array), not just the
      // replacement — the partner replaces its whole deposit fan-out set.
      _queueOwnOhAnnounce(channelId);
      await _sendPendingOhUpdate(channelId);
    } finally {
      if (!turn.isCompleted) turn.complete();
      _failoversInProgress.remove(channelId);
      if (RpDiag.enabled) {
        RpDiag.emit(DiagEvt.ohFailover, {
          DiagKey.phase: 'done',
          DiagKey.mailbox: _hexEncode(oldOh.ohId),
          DiagKey.channel: channelId,
          DiagKey.from: oldOh.serverEndpoint,
          DiagKey.to: diagReplacement?.serverEndpoint,
          DiagKey.toMailbox: diagReplacement == null
              ? null
              : _hexEncode(diagReplacement.ohId),
          DiagKey.result: diagResult,
        });
      }
    }
  }

  /// Emits the current own-OH set of [channelId] (T42) so the app layer syncs
  /// its persisted rows to exactly this set — additions (redundancy top-up)
  /// and failover replacements both flow through here, replacing the old
  /// per-channel handle rows.
  void _emitOwnOhSet(String channelId) {
    final set = _registeredOHs
        .where((oh) => oh.channelId == channelId)
        .toList();
    // The set is a REPLACEMENT instruction, so an empty one would mean "this
    // channel has no mailbox any more" — a state the app cannot act on today
    // (it would only drop the persisted rows and the replay entries). Both
    // call sites run after a successful registration, so this never fires;
    // the guard keeps [OwnOhSetUpdate.handles]'s never-empty contract true.
    if (set.isEmpty) return;
    // The stored rows of the other protocol stay until they expire.
    set.addAll(_inactiveOHs.where((oh) => oh.channelId == channelId));
    _emitState(OwnOhSetUpdate(channelId: channelId, handles: set));
    // T44: our OH set just changed — refresh the rendezvous record so peers
    // can still find us over the DHT (publish on every own-OH change). Gated on
    // relay availability so a single-node network schedules no work here.
    if (_hasRendezvousRelays) {
      unawaited(_publishRendezvousIfChanged(channelId));
    }
  }

  /// T44: if our OH set for [channelId] changed, republish the rendezvous
  /// record. Best-effort — a failed publish is retried on the next change and
  /// by the daily refresh.
  /// Cheap count of known nodes that could serve as garlic relays (have both a
  /// KademliaId and a 32-byte X25519 encryption key). Rendezvous store/lookup
  /// must travel garlic-wrapped to a REMOTE node, so it is only meaningful with
  /// at least two such nodes (the connected submit node plus one relay). On an
  /// isolated single-node network this is 1, keeping the whole rendezvous
  /// network layer dormant so it never competes with the mailbox pairing path.
  bool get _hasRendezvousRelays {
    if (protocol24) {
      // from key bundles: a relay besides the node the packet goes through
      final submit = _sendablePeers.firstOrNull?.discoveredNodeId;
      return submit != null &&
          (_bundleHops?.hasRelay(excludeNodeIds: {submit}) ?? false);
    }
    var n = 0;
    final keyHexLength = crypto.onion.dh.publicKeyLength * 2;
    for (final address in _peerRepository.knownAddresses) {
      final peer = _peerRepository.getPeer(address);
      if (peer?.nodeId == null) continue;
      if (peer?.encryptionPublicKey?.length != keyHexLength) continue;
      if (++n >= 2) return true;
    }
    return false;
  }

  Future<void> _publishRendezvousIfChanged(
    String channelId, {
    bool freshRegistration = false,
  }) async {
    if (!_hasRendezvousRelays) return;
    if (!_rendezvous.knows(channelId)) return;
    final descriptors = _ownDescriptorsFor(channelId);
    if (descriptors.isEmpty) return;
    if (!_rendezvous.setOwnOhs(channelId, descriptors)) return;
    // T160: the one blind write there is — the creator's very first publish,
    // straight from registering the channel's first own mailbox in this
    // process (channel creation). Everything else reads first.
    if (freshRegistration &&
        _rendezvous.isCreatorOf(channelId) == true &&
        _creatorFirstPublishUsed.add(channelId) &&
        !_rendezvousPublishedOnce.contains(channelId) &&
        !_rendezvous.knowsCounterpartEntry(channelId) &&
        !_hasCounterpartOh(channelId) &&
        !_contactLost.contains(channelId) &&
        !_inactiveOHs.any((oh) => oh.channelId == channelId) &&
        _registeredOHs.where((oh) => oh.channelId == channelId).length == 1) {
      _creatorFirstPublish.add(channelId);
    }
    // Force a republish of the changed set (drop any prior publish stamp so
    // the poll-cycle retry also kicks in should this attempt find no hops).
    _lastRendezvousPublish.remove(channelId);
    await _publishRendezvous(channelId);
  }

  /// T44/T160: publishes the channel's rendezvous record — after READING it
  /// first whenever this side knows no entry of the counterpart
  /// ([_needsReadBeforeWrite]). A publish requested while such a read is in
  /// flight returns: the held publish writes the current own-OH set when it
  /// ends, so nothing is lost.
  Future<void> _publishRendezvous(String channelId) async {
    // Review 2/Q2: the creation exemption is used up by the FIRST attempt,
    // whatever its outcome — a retry seconds or hours later (no sendable
    // peer, no hops, a build error the first time) may come after the
    // joiner has written, so it reads first like any other publish.
    final blindFirst = _creatorFirstPublish.remove(channelId);
    if (_prePublishHolds.containsKey(channelId)) return;
    if (blindFirst) {
      await _publishRendezvousNow(channelId);
      return;
    }
    if (_needsReadBeforeWrite(channelId)) {
      if (_contactLost.contains(channelId) &&
          !_hasCounterpartOh(channelId) &&
          !_pairingSequenceStarted.contains(channelId) &&
          !_takeSearchPlace(channelId)) {
        return;
      }
      await _publishAfterRead(channelId);
      return;
    }
    await _publishRendezvousNow(channelId);
  }

  /// T160: a side that knows no entry of the counterpart must not write the
  /// channel's ONE rendezvous record before it has read it. The node keeps
  /// only the newest record (`KadStoreManager.put`, strictly higher
  /// timestamp wins), so a blind write replaces every entry the writer has
  /// not seen. This holds for EVERY publish of such a side — first,
  /// change-driven and periodic, joiner and creator alike: a joiner whose
  /// read timed out has written only itself, and a creator that was offline
  /// at the scan, restarted, or registered late would otherwise erase the
  /// joiner on each 3-minute republish while neither side reads (review
  /// P1/P2/P4). The single exception is the creator's first publish at
  /// channel creation ([_creatorFirstPublish]): there is nothing to read yet,
  /// and holding it would only widen the window in which a quick scan finds
  /// no record at all.
  bool _needsReadBeforeWrite(String channelId) =>
      _rendezvous.knows(channelId) &&
      !_rendezvous.knowsCounterpartEntry(channelId);

  /// Whether a mailbox of the partner is known that a route can end at.
  bool _hasCounterpartOh(String channelId) =>
      _channelCounterpartOhSet[channelId]?.any(
        (t) => t.ohId.length == GarlicHop.nodeIdLength,
      ) ??
      false;

  /// T160: read-before-write. Sends today's lookup first and holds the
  /// publish until a record found under today's key has been merged (see
  /// [_PrePublishHold] for why nothing else releases it) — at most
  /// [RendezvousTiming.prePublishHoldMax], four times that when the lookup
  /// got no answer at all and is asked again (T239): a counterpart that is
  /// offline or whose store was lost must not keep this side out of the DHT.
  /// The held publish writes the MERGED record. If no lookup could be sent
  /// (no relay hops, no own mailbox) nothing is written; the republish sweep
  /// retries, with the read first.
  ///
  /// A joiner that does not know the counterpart's mailboxes yet also starts
  /// its pairing lookup sequence here (once per channel and worker), and its
  /// first round asks yesterday's key too — on its own route, a moment
  /// later — so a creator that last published before UTC midnight is found.
  Future<void> _publishAfterRead(String channelId) async {
    final removals = _unregistrations[channelId];
    final hold = _PrePublishHold();
    _prePublishHolds[channelId] = hold;
    var sent = 0;
    try {
      // Review 2/Q5: the sequence (and with it the first round's
      // yesterday lookup) starts only with a lookup that actually went out;
      // a read that could not be sent leaves it for the next attempt.
      final wantsPairing =
          (_rendezvous.isCreatorOf(channelId) == false ||
              _contactLost.contains(channelId)) &&
          !_hasCounterpartOh(channelId) &&
          !_pairingSequenceStarted.contains(channelId);
      sent = await _lookupRendezvous(
        channelId,
        force: true,
        includeYesterday: wantsPairing,
        hold: hold,
      );
      if (_unregistrations[channelId] != removals) return;
      if (wantsPairing && sent > 0 && _pairingSequenceStarted.add(channelId)) {
        _schedulePairingLookup(channelId);
      }
      if (sent > 0) {
        final holdMax = _rendezvousTiming.prePublishHoldMax;
        RpLog.debug(
          'RedPandaLightClient: rendezvous publish for $channelId held until '
          'the lookup answers (max ${holdMax.inMilliseconds} ms)',
        );
        Future<bool> within(Completer<void> completer) => completer.future
            .then((_) => true)
            .timeout(holdMax, onTimeout: () => false);
        if (!await within(hold.done)) {
          // T239: "no record" usually arrives shortly after the first wait,
          // so wait once more for any answer. Without one, ask again, on a
          // route that avoids the node asked last, before writing.
          var heard = await within(hold.any);
          for (var i = 0; i < 2 && !heard; i++) {
            if (_unregistrations[channelId] != removals) return;
            final again = await _sendRendezvousLookup(
              channelId,
              force: true,
              hold: hold,
              avoidExitNodeId: _lastLookupExit[channelId],
            );
            if (again == 0) break;
            heard = await within(hold.any);
          }
        }
        if (!hold.done.isCompleted) {
          RpLog.info(
            'RedPandaLightClient: rendezvous lookup for $channelId brought '
            'no record while the publish was held — publishing the own '
            'entry anyway (a late answer still merges and republishes)',
          );
        }
      }
    } catch (e) {
      RpLog.info(
        'RedPandaLightClient: rendezvous read-before-write for $channelId '
        'failed: $e',
      );
    } finally {
      if (identical(_prePublishHolds[channelId], hold)) {
        _prePublishHolds.remove(channelId);
      }
    }
    if (_disconnected || _unregistrations[channelId] != removals) return;
    if (sent == 0) {
      _endSearch(channelId);
      // Nothing was read, so nothing may be written. The stamp stays as it
      // was: a never-published or changed set retries on the next sweep
      // (30 s), a periodic refresh on the one after.
      RpLog.debug(
        'RedPandaLightClient: rendezvous publish for $channelId deferred — '
        'no lookup could be sent',
      );
      return;
    }
    _lastRendezvousPublish.remove(channelId);
    await _publishRendezvousNow(channelId);
    if (_unregistrations[channelId] != removals) return;
    // Read and published: the slow steps that follow need no place. A quick
    // answer keeps it a little longer, or many chats would start as one burst.
    if (hold.done.isCompleted && _searching.contains(channelId)) {
      _searchPlaceTimers[channelId] = (_createTimer ?? Timer.new)(
        searchPlacePause,
        () => _endSearch(channelId),
      );
    } else {
      _endSearch(channelId);
    }
  }

  /// T160: the creator's first publish at channel creation — the only one
  /// that does not read first (see [_needsReadBeforeWrite]).
  final Set<String> _creatorFirstPublish = {};

  /// Channels whose creation exemption has been granted once (it is never
  /// granted again in this worker, review 2/Q2).
  final Set<String> _creatorFirstPublishUsed = {};

  /// Channels this worker has published a rendezvous record for.
  final Set<String> _rendezvousPublishedOnce = {};

  /// T44: builds the signed rendezvous record and stores it in the DHT via a
  /// `record_store` garlic packet routed to a REMOTE node (the connected node
  /// never sees the query interest). Best-effort, no response.
  Future<bool> _publishRendezvousNow(String channelId) async {
    final removals = _unregistrations[channelId];
    try {
      final submitVia = _sendablePeers.firstOrNull;
      if (submitVia == null) return false;
      // Select hops BEFORE building the record so the per-poll-cycle retry does
      // no signing/AEAD work while no relay path exists (e.g. a single-node
      // network) — it just no-ops until hops appear.
      final path = _selectGarlicPath(channelId, submitVia);
      if (path.isEmpty) {
        RpLog.debug(
          'RedPandaLightClient: rendezvous publish for $channelId skipped — '
          'no relay hops known',
        );
        return false;
      }
      final now = _now().millisecondsSinceEpoch;
      final store = await _rendezvous.buildSignedStore(channelId, now);
      if (store == null) return false;
      final packet = await _onion.recordStore(path: path, kademliaStore: store);
      if (_unregistrations[channelId] != removals) return false;
      _submit(submitVia, packet);
      // Mark as published only on an actual send with hops — otherwise the
      // poll cycle keeps retrying until garlic hops become available (the
      // publish-on-registration can race ahead of hop discovery).
      _lastRendezvousPublish[channelId] = DateTime.now();
      _rendezvousPublishedOnce.add(channelId);
      RpLog.debug(
        'RedPandaLightClient: published rendezvous record for $channelId over '
        '${path.length} hops',
      );
      return true;
    } catch (e) {
      RpLog.info('RedPandaLightClient: rendezvous publish failed: $e');
      return false;
    }
  }

  /// T44: recovery — all of a counterpart's OHs are unreachable, so look the channel's
  /// rendezvous record up over the DHT (today's key, then yesterday's) and
  /// adopt the counterpart's current OH list. The lookups travel garlic-wrapped to a
  /// remote node; the answer returns via a reverse-garlic return path into our
  /// own OH mailbox and is correlated in the fetch loop by its ack tag.
  Future<void> _recoverViaRendezvous(String channelId) async {
    await _lookupRendezvous(channelId, includeYesterday: true);
  }

  /// T160/P6: one lookup round — today's key now and, if [includeYesterday],
  /// yesterday's key after [RendezvousTiming.yesterdayOffset] on a route of
  /// its own that avoids today's executing node, so no single node sees
  /// both UTC-day keys of the channel together. Returns how many of today's
  /// lookups went out; never throws.
  Future<int> _lookupRendezvous(
    String channelId, {
    bool force = false,
    bool includeYesterday = false,
    _PrePublishHold? hold,
  }) async {
    final removals = _unregistrations[channelId];
    final sent = await _sendRendezvousLookup(
      channelId,
      force: force,
      hold: hold,
    );
    if (sent > 0 &&
        includeYesterday &&
        _unregistrations[channelId] == removals) {
      final avoid = _lastLookupExit[channelId];
      _yesterdayLookupTimers[channelId]?.cancel();
      _yesterdayLookupTimers[channelId] = Timer(
        _rendezvousTiming.yesterdayOffset(),
        () {
          _yesterdayLookupTimers.remove(channelId);
          if (_disconnected) return;
          unawaited(
            _sendRendezvousLookup(
              channelId,
              force: true,
              day: 1,
              hold: _prePublishHolds[channelId],
              avoidExitNodeId: avoid,
            ),
          );
        },
      );
    }
    return sent;
  }

  /// The executing (last forward) node of each channel's latest today-key
  /// lookup — yesterday's lookup of the same round avoids it (P6).
  final Map<String, String> _lastLookupExit = {};

  /// The executing node of each channel's latest yesterday-key lookup.
  final Map<String, String> _lastYesterdayExit = {};
  final Map<String, Timer> _yesterdayLookupTimers = {};

  /// Sends ONE rendezvous lookup of [channelId] — today's key ([day] 0) or
  /// yesterday's ([day] 1) — and returns how many went out (0 or 1); never
  /// throws. Throttled to one attempt per [_recoveryMinInterval] unless
  /// [force]d — the T160 pairing sequence runs on its own bounded schedule,
  /// and its attempts stamp the throttle so the failing sends of the same
  /// pairing do not pile extra lookups on top. A [hold] gets the lookup's
  /// ack tag before the packet leaves, so its answer is correlated with the
  /// held publish however early it comes back.
  Future<int> _sendRendezvousLookup(
    String channelId, {
    bool force = false,
    int day = 0,
    _PrePublishHold? hold,
    String? avoidExitNodeId,
  }) async {
    try {
      return await _sendRendezvousLookupUnguarded(
        channelId,
        force: force,
        day: day,
        hold: hold,
        avoidExitNodeId: avoidExitNodeId,
      );
    } catch (e) {
      RpLog.info('RedPandaLightClient: rendezvous lookup failed: $e');
      return 0;
    }
  }

  Future<int> _sendRendezvousLookupUnguarded(
    String channelId, {
    required bool force,
    required int day,
    required _PrePublishHold? hold,
    required String? avoidExitNodeId,
  }) async {
    final removals = _unregistrations[channelId];
    if (!_hasRendezvousRelays) return 0;
    if (!_rendezvous.knows(channelId)) return 0;
    // Throttle first (before any peer scan / key derivation): recovery fires
    // on every failing send/deposit, so a retry burst must be cheaply rejected.
    final nowThrottle = _now();
    final lastAttempt = _lastRecoveryAttempt[channelId];
    if (!force &&
        lastAttempt != null &&
        nowThrottle.difference(lastAttempt) < _recoveryMinInterval) {
      return 0;
    }
    final submitVia = _sendablePeers.firstOrNull;
    if (submitVia == null) return 0;
    final ownOh = _ownOhFor(channelId, needsEndpoint: true);
    if (ownOh == null) return 0; // need an own mailbox to receive the answer

    // Select the relay path FIRST. A record_lookup can only travel
    // garlic-wrapped to a remote node, so with no eligible hops (e.g. a
    // single-node network) recovery is impossible — bail out BEFORE the
    // key-derivation work. This is critical: the derivations below run pure-
    // Dart Ed25519/X25519 keygen on the single-threaded network isolate, and
    // recovery is triggered on every send failure — doing that keygen when we
    // could never send would stall the isolate (fetch/register timeouts).
    // T239: a repeated lookup of today's key only ends elsewhere: not at the
    // node asked last and, if possible, not at the one asked for yesterday's.
    // The node asked last stays off the whole route if a route of the usual
    // length can be built without it.
    final repeated = day == 0 && avoidExitNodeId != null;
    var path = _selectGarlicPath(
      channelId,
      submitVia,
      avoidExitNodeId: avoidExitNodeId,
    );
    if (repeated) {
      if (path.length < defaultHopCount) {
        path = _selectGarlicPath(channelId, submitVia);
      }
      final yesterdayExit = _lastYesterdayExit[channelId];
      for (final avoid in [
        {avoidExitNodeId, ?yesterdayExit},
        {avoidExitNodeId},
      ]) {
        final end = path.hops.lastIndexWhere(
          (hop) => !avoid.contains(_hexEncode(hop.nodeId)),
        );
        if (end < 0) continue;
        path = path.withHops([
          for (var i = 0; i < path.length; i++)
            if (i != end) path.hops[i],
          path.hops[end],
        ]);
        break;
      }
    }
    if (path.isEmpty && avoidExitNodeId != null) {
      // Review 2/Q1: in a small network today's executing node may be the
      // only candidate. Losing yesterday's lookup (a creator offline across
      // UTC midnight would stay unfindable) is worse than one node seeing
      // both keys, so fall back to an ordinary route — still a separate
      // packet, still offset in time.
      path = _selectGarlicPath(channelId, submitVia);
      if (path.isNotEmpty) {
        RpLog.info(
          'RedPandaLightClient: no route avoids the node of the previous '
          'rendezvous lookup — this one takes an ordinary route',
        );
      }
    }
    if (path.isEmpty) return 0;
    (day == 0 ? _lastLookupExit : _lastYesterdayExit)[channelId] = _hexEncode(
      path.hops.last.nodeId,
    );

    // Commit to an attempt only now that we know it can actually be sent.
    _lastRecoveryAttempt[channelId] = nowThrottle;

    // T162: closed by our mailbox host like every own-mailbox path, so the
    // answer is deposited there instead of being resolved via the DHT.
    final exit = _hexEncode(path.hops.last.nodeId);
    final back = _startingElsewhere(
      _closeAtOwnHost(
        _onion.selectPath(
          count: defaultHopCount,
          closingNodeId: _ownHostId(ownOh),
          excludeAddresses: {
            ..._hostAddresses(ownOh.serverEndpoint),
            submitVia.address,
          },
          excludeNodeIds: {
            ?submitVia.discoveredNodeId,
            ?_hostNodeId(ownOh.serverEndpoint),
          },
        ),
        ownOh,
      ),
      ownOh,
      exit: exit,
      depositor: exit,
    );
    final now = _now().millisecondsSinceEpoch;
    final addresses = await _rendezvous.lookupAddresses(channelId, now);
    if (_unregistrations[channelId] != removals) return 0;
    final askedAtMs = now - day * Duration.millisecondsPerDay;
    var sent = 0;
    for (final address in [addresses[day]]) {
      String? tag;
      try {
        final ackTag = crypto.random.bytes(GarlicBuilder.sessionTagLength);
        final ackTagHex = _hexEncode(ackTag);
        tag = ackTagHex;
        _recordLookupTags[ackTagHex] = (
          channelId: channelId,
          askedAtMs: askedAtMs,
        );
        hold?.track(ackTagHex, decisive: day == 0);
        _recordLookupTagCreatedAt[ackTagHex] = DateTime.now();
        final packet = await _onion.recordLookup(
          path: path,
          recordKey: address.recordKey,
          signerId: address.signerId,
          returnPath: _onion.returnPath(
            ackOhId: ownOh.ohId,
            ackSessionTag: ackTag,
            path: back,
          ),
        );
        if (_unregistrations[channelId] != removals) {
          _recordLookupTags.remove(ackTagHex);
          _recordLookupTagCreatedAt.remove(ackTagHex);
          break;
        }
        _submit(submitVia, packet);
        sent++;
        RpLog.debug(
          'RedPandaLightClient: rendezvous lookup for $channelId sent over '
          '${path.length} hops',
        );
      } catch (e) {
        if (protocol24 && tag != null) {
          _recordLookupTags.remove(tag);
          _recordLookupTagCreatedAt.remove(tag);
        }
        RpLog.info('RedPandaLightClient: rendezvous lookup failed: $e');
      }
    }
    return sent;
  }

  /// Minimum spacing between rendezvous recovery attempts per channel.
  static const Duration _recoveryMinInterval = Duration(seconds: 30);
  final Map<String, DateTime> _lastRecoveryAttempt = {};

  /// T160: publishes held until their read-before-write lookup answered.
  final Map<String, _PrePublishHold> _prePublishHolds = {};

  /// T160: channels whose pairing lookup sequence has been started (once
  /// per channel and worker).
  final Set<String> _pairingSequenceStarted = {};

  /// T160: the pending timer and the attempts used of each channel's
  /// pairing lookup sequence.
  final Map<String, Timer> _pairingLookupTimers = {};
  final Map<String, int> _pairingLookupAttempts = {};

  /// Number of pairing lookups sent for [channelId] after the first one
  /// (diagnostics and tests).
  int pairingLookupAttemptsOf(String channelId) =>
      _pairingLookupAttempts[channelId] ?? 0;

  /// Whether the pairing lookup sequence of [channelId] is still running.
  bool pairingLookupsActive(String channelId) =>
      _pairingLookupTimers.containsKey(channelId);

  /// Arms the next step of the T160 pairing lookup sequence of [channelId]
  /// ([RendezvousTiming.pairingDelay]: jittered, today's key only — the
  /// first round already asked yesterday's). A step that fails still arms
  /// the next one: the sequence ends only when it is used up or the
  /// counterpart is known. For a lost contact nobody waits with a QR code, so
  /// its sequence leaves out the dense first steps.
  void _schedulePairingLookup(String channelId) {
    if (_disconnected) return;
    final attempt =
        _pairingLookupAttempts[channelId] ??
        (_contactLost.contains(channelId)
            ? RendezvousTiming.densePairingSteps
            : 0);
    if (attempt >= _rendezvousTiming.pairingLookupDelays.length) {
      RpLog.info(
        'RedPandaLightClient: pairing lookups for $channelId exhausted '
        'without a counterpart mailbox — falling back to the failing-send '
        'recovery and the read before every republish',
      );
      _endSearch(channelId);
      return;
    }
    _pairingLookupTimers[channelId]?.cancel();
    _pairingLookupTimers[channelId] = (_createTimer ?? Timer.new)(
      _rendezvousTiming.pairingDelay(attempt),
      () {
        _pairingLookupTimers.remove(channelId);
        if (_disconnected || !_rendezvous.knows(channelId)) return;
        if (_hasCounterpartOh(channelId)) {
          _endSearch(channelId);
          return;
        }
        _pairingLookupAttempts[channelId] = attempt + 1;
        final removals = _unregistrations[channelId];
        unawaited(
          // Review 2/Q4: a hold still waiting (its first answer lost) is
          // released by the found answer of this step as well.
          _lookupRendezvous(
                channelId,
                force: true,
                hold: _prePublishHolds[channelId],
              )
              .catchError((Object e) {
                RpLog.info(
                  'RedPandaLightClient: pairing lookup for $channelId '
                  'failed: $e',
                );
                return 0;
              })
              .whenComplete(() {
                if (_unregistrations[channelId] == removals) {
                  _schedulePairingLookup(channelId);
                }
              }),
        );
      },
    );
  }

  void _stopPairingLookups(String channelId) {
    _pairingLookupTimers.remove(channelId)?.cancel();
    _endSearch(channelId);
  }

  /// T44: handles a `record_lookup` reverse-garlic answer
  /// (`[1 status][KademliaStore]`). On a found + valid + newer record, adopts
  /// the counterpart's OH list into the deposit fan-out set.
  Future<void> _handleRecordLookupAnswer(
    String channelId,
    List<int> payload, {
    required int askedAtMs,
    String? tagHex,
  }) async {
    try {
      if (payload.isEmpty) return;
      final status = payload[0];
      if (status == 0) {
        // Info, not debug: a visible found=false streak lets a CI timeout log
        // name its cause (e.g. a lost first store waiting out the 3-minute
        // republish window) instead of timing out silently (T91/TD023).
        RpLog.info(
          'RedPandaLightClient: rendezvous lookup for $channelId — no record',
        );
        _prePublishHolds[channelId]?.answered(tagHex, found: false);
        return;
      }
      if (payload.length < 2) {
        // Distinct from "no record": status claims found but the record bytes
        // are missing — that is a malformed answer, not an empty DHT.
        RpLog.info(
          'RedPandaLightClient: rendezvous lookup for $channelId — malformed '
          'answer (status $status, no record bytes)',
        );
        _prePublishHolds[channelId]?.answered(tagHex, found: false);
        return;
      }
      final now = _now().millisecondsSinceEpoch;
      final removals = _unregistrations[channelId];
      final mergeStateBefore = _rendezvous.exportMergeState(channelId);
      final resolved = await _rendezvous.applyStore(
        channelId,
        payload.sublist(1),
        askedAtMs: askedAtMs,
        nowMs: now,
      );
      if (_unregistrations[channelId] != removals) return;
      final counterpartOhs = _contactMailboxes(
        resolved?.counterpartOhs ?? const [],
      );
      // T160: a held publish waits for exactly this — the merge state now
      // holds whatever the record carried, so the held publish writes the
      // merged record. An invalid record counts as "nothing found".
      final hold = _prePublishHolds[channelId];
      if (hold != null) {
        hold.answered(tagHex, found: resolved != null);
        // Review 2/Q3: a record found under YESTERDAY's key was merged but
        // does not release the hold, and adopting its mailboxes ends the
        // pairing sequence — ask today's key once more (on a fresh route),
        // so the held write can carry today's creator entry instead of
        // waiting out the hold and writing yesterday's over it.
        if (resolved != null && hold.claimTodayReask(tagHex)) {
          unawaited(_sendRendezvousLookup(channelId, force: true, hold: hold));
        }
      } else if (resolved != null && resolved.needsRepair) {
        // T160 read-repair: the record in the DHT lacks what we know — either
        // someone wrote it without our current entry (the node keeps only
        // the newest record), or this answer taught us an entry our own last
        // write did not carry (a late answer after a timed-out hold). Write
        // the merged record so the entries of every side survive.
        RpLog.info(
          'RedPandaLightClient: rendezvous record for $channelId lacks an '
          'entry we know — republishing the merged record',
        );
        _lastRendezvousPublish.remove(channelId);
        unawaited(_publishRendezvousNow(channelId));
      }
      // TD117: the merge state is the only place the counterpart's entry_ts
      // lives, and a resolved record is the only way we learn about OTHER
      // participants (publishing also touches the state, but only to re-stamp
      // our own entry from live state, which a respawned worker regenerates).
      // Emit before the early-outs below: a record can advance a third
      // participant (or a counterpart entry that carries no newer OH list)
      // without changing the deposit set, and that knowledge must still
      // survive a respawn. Two lookups in flight (today's + yesterday's key)
      // may both emit; each snapshot is the full current state, so a
      // duplicate is harmless.
      final mergeStateAfter = _rendezvous.exportMergeState(channelId);
      if (mergeStateAfter != null && mergeStateAfter != mergeStateBefore) {
        _emitState(
          RendezvousStateUpdate(
            channelId: channelId,
            mergeStateJson: mergeStateAfter,
          ),
        );
      }
      if (counterpartOhs.isEmpty) return;
      final changed = _replaceCounterpartOhSet(channelId, counterpartOhs);
      if (changed) {
        _emitCounterpartOhUpdate(channelId, counterpartOhs);
        RpLog.info(
          'RedPandaLightClient: rendezvous recovery for $channelId adopted '
          '${counterpartOhs.length} counterpart OH(s) from the DHT record',
        );
        // T161: we found the counterpart over the DHT, so the counterpart
        // has most likely never heard of OUR mailboxes (a joiner's first
        // contact, or a heal after the counterpart lost our set). Announce
        // the full own set in-band right away — before this, the only
        // announce was the one queued at the redundancy top-up, which was
        // dropped because no counterpart mailbox was known at that time.
        _queueOwnOhAnnounce(channelId);
        unawaited(
          _sendPendingOhUpdate(channelId).catchError((Object e) {
            RpLog.info(
              'RedPandaLightClient: oh_update announce after the rendezvous '
              'adoption for $channelId failed (will retry on the poll '
              'loop): $e',
            );
          }),
        );
      }
    } catch (e) {
      RpLog.info('RedPandaLightClient: rendezvous answer decode failed: $e');
    }
  }

  /// Queues an `oh_update` announce of the current own-OH descriptor array
  /// for [channelId] (T42). A pending announce for the channel is replaced
  /// (the newest set supersedes it).
  void _queueOwnOhAnnounce(String channelId) {
    final descriptors = _ownDescriptorsFor(channelId);
    if (descriptors.isEmpty) return;
    final random = Random.secure();
    _pendingOhUpdates[channelId] = _PendingOhUpdate(
      messageId: Uint8List.fromList(
        List<int>.generate(16, (_) => random.nextInt(256)),
      ),
      descriptorsJson: jsonEncode(
        descriptors.map((d) => d.toJsonMap()).toList(),
      ),
    );
  }

  /// Whether an own-mailbox `oh_update` announce is waiting to be sent for
  /// [channelId] (diagnostics and tests).
  bool hasPendingOhAnnounce(String channelId) =>
      _pendingOhUpdates.containsKey(channelId);

  /// Test seam: queues the announce exactly like the redundancy top-up and
  /// the failover do (both need several verified nodes to get there).
  @visibleForTesting
  void queueOwnOhAnnounceForTesting(String channelId) =>
      _queueOwnOhAnnounce(channelId);

  /// Test seam: one announce attempt, as the poll loop makes it.
  @visibleForTesting
  Future<void> flushPendingOhAnnounceForTesting(String channelId) =>
      _sendPendingOhUpdate(channelId);

  /// Remaining re-send budget of the pending announce (tests).
  @visibleForTesting
  int? pendingOhAnnounceSendsLeftForTesting(String channelId) =>
      _pendingOhUpdates[channelId]?.remainingSends;

  /// Redundancy fixed at k=3 own mailboxes on disjoint nodes (T42). Not a
  /// configuration knob — hard-coded per the plan.
  ///
  /// Bounded from above by the rendezvous record: the whole own OH set is
  /// published into the fixed `ChannelRendezvous.recordSizeBytes` bucket (996
  /// usable bytes), where two participants at k=3 need ~556 bytes on IPv4 and
  /// ~700 on IPv6. k=3 is the last value that also fits three participants
  /// (~833 bytes on IPv4); k=4 overflows at three participants. An overflow
  /// surfaces only as a swallowed publish error, so raise the bucket on BOTH
  /// sides (backend `ChannelDht.RECORD_SIZE_BYTES`) before raising k.
  static const int ohRedundancy = 3;

  /// How often the poll cycle tops channels up to [ohRedundancy] (T111).
  /// The sweep itself is cheap when nothing is missing, but a top-up performs
  /// OH registrations, so it must not run at the fast chat cadence.
  static const Duration redundancySweepInterval = Duration(minutes: 1);
  DateTime? _lastRedundancySweep;

  /// Guards re-entry: the sweep is started fire-and-forget by the poll cycle,
  /// so a slow one must not be joined by the next cycle's.
  bool _redundancySweepInProgress = false;

  /// Node ids that refused a registration during the current sweep.
  final Set<String> _refusedInSweep = {};

  /// Channels the previous sweep found without any own mailbox.
  final Set<String> _channelsWithoutMailbox = {};

  /// Tops every known channel up to [ohRedundancy] own mailboxes (T42),
  /// throttled to [redundancySweepInterval]. Mailboxes of an earlier app
  /// version do not count, so a channel holding only those gets new ones (T234).
  /// Expired ones are renewed or replaced ([_settleExpired]). A channel without ANY mailbox is served from
  /// the second sweep in a row on: its first mailbox normally comes from the
  /// app layer (which needs the descriptor for the QR code and the rendezvous
  /// record), and the interval keeps the sweep from racing that registration.
  ///
  /// Public like [checkAndRenewExpiringHandles], the other periodic
  /// maintenance task: the poll cycle drives it, tests call it directly.
  Future<void> sweepOhRedundancy() async {
    // T234: a sweep over a half-restored set would register too much and
    // publish an own set that drops the rest.
    if (_restorePending || _redundancySweepInProgress) return;
    final now = _now();
    if (_isWithin(_lastRedundancySweep, redundancySweepInterval)) return;
    _lastRedundancySweep = now;
    _refusedInSweep.clear();
    _silentInSweep.clear();
    _redundancySweepInProgress = true;
    try {
      for (final oh in _inactiveOHs.where(_isExpired).toList()) {
        _inactiveOHs.remove(oh);
        _emitState(OwnOhRemovedUpdate(ohId: oh.ohId, channelId: oh.channelId));
      }
      for (final oh in List.of(_registeredOHs)) {
        if (_givenUp[oh] == true) continue;
        if (!_isExpired(oh)) {
          _refusedSince.remove(_hexEncode(oh.ohId));
          _expiredAtRestore.remove(_hexEncode(oh.ohId));
          continue;
        }
        try {
          await _settleExpired(oh);
        } catch (e) {
          RpLog.info(
            'RedPandaLightClient: expired mailbox ${_hexEncode(oh.ohId)}: $e',
          );
        }
      }
      for (final channelId in _restoredChannels.toList()) {
        // removed during this sweep
        if (!_restoredChannels.contains(channelId)) continue;
        if (_registeredOHs.any((oh) => oh.channelId == channelId)) {
          _channelsWithoutMailbox.remove(channelId);
        } else if (_channelsWithoutMailbox.add(channelId)) {
          continue;
        }
        // A T21 failover is mid-flight: its dead handle still counts towards
        // the redundancy target, so a top-up now would register against a set
        // that is about to change — and `_failoverOwnHandle` is written on the
        // assumption that nothing else registers for the channel meanwhile.
        // The next sweep sees the settled set.
        if (_failoversInProgress.contains(channelId)) continue;
        try {
          await ensureOhRedundancy(channelId);
        } catch (e) {
          RpLog.info(
            'RedPandaLightClient: OH redundancy top-up for $channelId '
            'failed: $e',
          );
        }
      }
      for (final group in _groups.values.toList()) {
        try {
          await _sweepGroupMailbox(group);
          await _tendGroup(group);
        } catch (e) {
          RpLog.info(
            'RedPandaLightClient: mailbox pass for group ${group.groupId} '
            'failed: $e',
          );
        }
      }
    } finally {
      _redundancySweepInProgress = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Group mailboxes of the derived form (T234)
  // ---------------------------------------------------------------------------

  /// Longest pause between two sends of an unconfirmed mailbox announcement.
  static const Duration maxAnnouncementPause = Duration(minutes: 30);

  /// Behave like an app version that does not know group mailbox updates: it
  /// ignores them and moves no group mailbox.
  @visibleForTesting
  bool ignoresGroupMailboxesForTesting = false;

  /// One sweep for [group]: give it a derived mailbox if it has none
  /// and tell the other members, admin or not.
  Future<void> _sweepGroupMailbox(_GroupState group) async {
    if (ignoresGroupMailboxesForTesting || _isGone(group)) return;
    if (_ownGroupMailboxes(group).every(_isReplaceable)) {
      // Without any mailbox: from the second sweep in a row on, like a
      // channel (the first one normally comes from the app layer).
      if (!_registeredOHs.any((oh) => oh.channelId == group.groupId) &&
          _channelsWithoutMailbox.add(group.groupId)) {
        return;
      }
      if (!await _registerGroupMailbox(group)) return;
    }
    _channelsWithoutMailbox.remove(group.groupId);
    if (group.session.hasEpoch && !group.ledger.isOut) {
      await _announceGroupMailbox(group);
    }
  }

  /// Registers a mailbox for [group], in the place of a replaceable one if
  /// there is one; a refusing node is passed over for the next one.
  Future<bool> _registerGroupMailbox(_GroupState group) async {
    while (!_isGone(group)) {
      final replaceable = _registeredOHs
          .where((oh) => oh.channelId == group.groupId && _isReplaceable(oh))
          .toList();
      final hosts = <String>{
        for (final oh in replaceable) ..._hostAddresses(oh.serverEndpoint),
      };
      final skipped = {
        ..._nodesRefusingSince(_lastRedundancySweep!),
        ..._refusedInSweep,
        for (final oh in replaceable) ?_hostNodeId(oh.serverEndpoint),
      };
      if (!_sendablePeers.any(
        (p) =>
            !hosts.contains(p.address) &&
            _nodeIdOf(p) != null &&
            !skipped.contains(p.discoveredNodeId),
      )) {
        return false;
      }
      try {
        final registration = await registerOutboundHandle(
          channelId: group.groupId,
          excludeEndpoints: hosts,
          excludeNodeIds: skipped,
          diagPurpose: 'redundancy',
          refusedNodes: _refusedInSweep,
          replaces: replaceable.firstOrNull,
          takeOverIf: replaceable.isEmpty
              ? null
              : () => _stillToReplace(replaceable.first),
        );
        if (!_registeredOHs.contains(registration)) return false;
        if (registration.serverEndpoint != null) return true;
        _registeredOHs.remove(registration);
        return false;
      } on RateLimitException {
        continue;
      } on RegistrationRejectedException catch (e) {
        RpLog.info(
          'RedPandaLightClient: mailbox for group ${group.groupId} refused: $e',
        );
      }
    }
    return false;
  }

  /// The derived mailboxes of [group].
  List<OHRegistration> _ownGroupMailboxes(_GroupState group) {
    return [
      for (final oh in _registeredOHs)
        if (oh.channelId == group.groupId &&
            oh.isDerived &&
            oh.serverEndpoint != null)
          oh,
    ];
  }

  /// The derived own mailbox the own member entry has to be moved to; null
  /// while the entry already names one (or there is none to name).
  OHRegistration? _unannouncedGroupMailbox(_GroupState group) {
    final me = group.members
        .where((m) => m.memberIdHex == group.myMemberIdHex)
        .firstOrNull;
    if (me == null) return null;
    final own = _ownGroupMailboxes(group);
    final named = own.any(
      (oh) =>
          me.ohId != null &&
          _sameBytes(oh.ohId, me.ohId!) &&
          oh.serverEndpoint == me.ohEndpoint,
    );
    return named ? null : _preferredGroupMailbox(group);
  }

  /// The derived mailbox to tell others about: the one the own member entry
  /// names while it is still valid, else the first one.
  OHRegistration? _preferredGroupMailbox(_GroupState group) {
    final me = group.members
        .where((m) => m.memberIdHex == group.myMemberIdHex)
        .firstOrNull;
    final own = _ownGroupMailboxes(group);
    final named = own.where(
      (oh) =>
          me?.ohId != null &&
          _sameBytes(oh.ohId, me!.ohId!) &&
          !_isReplaceable(oh),
    );
    return named.firstOrNull ?? own.firstOrNull;
  }

  /// A new group message naming [mailbox] as the own one.
  Future<Uint8List> _encryptMailboxUpdate(
    _GroupState group,
    OHRegistration mailbox,
  ) async {
    final message = ChannelMessage(
      messageId: crypto.random.bytes(16),
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      content: '',
      groupControl: GroupControl.mailbox(
        MemberMailboxUpdate(
          ohId: mailbox.ohId,
          ohEndpoint: mailbox.serverEndpoint!,
        ),
      ).encode(),
    );
    final payload = await _batches.whenStored(
      group.groupId,
      () => group.ledger.encrypt(message.encode()),
    );
    _emitGroupState(group);
    return payload;
  }

  /// Tells every other member the own mailbox while the own entry in the
  /// member list names another one, and switches the entry once each of them
  /// has confirmed the deposit (R-ACK "stored"). Confirmations live in
  /// memory; after a restart everyone is told again.
  Future<void> _announceGroupMailbox(_GroupState group) async {
    final mailbox = _unannouncedGroupMailbox(group);
    if (mailbox == null) {
      group.announcement = null;
      return;
    }
    // One ciphertext per epoch and mailbox, re-sent as it is: the sender
    // chain does not advance while a member stays unconfirmed, and a member
    // that already has it drops the replay.
    final key =
        '${group.session.epoch}:${_hexEncode(mailbox.ohId)}:'
        '${mailbox.serverEndpoint}';
    var announcement = group.announcement;
    if (announcement == null || announcement.key != key) {
      announcement = _MailboxAnnouncement(
        key,
        await _encryptMailboxUpdate(group, mailbox),
        mailbox.ohId,
        mailbox.serverEndpoint!,
      );
      group.announcement = announcement;
    }
    final activePeer = _sendablePeers.firstOrNull;
    if (activePeer == null) return;
    // Sent again after 1, 2, 4 ... 30 minutes.
    final now = _lastRedundancySweep!;
    final due = announcement.nextSendAt;
    // A due time further off than any pause stems from a clock set back.
    if (due == null ||
        !now.isBefore(due) ||
        due.difference(now) > maxAnnouncementPause) {
      announcement.nextSendAt = now.add(announcement.pause);
      final doubled = announcement.pause * 2;
      announcement.pause = doubled < maxAnnouncementPause
          ? doubled
          : maxAnnouncementPause;
      for (final member in group.members) {
        if (member.memberIdHex == group.myMemberIdHex ||
            announcement.confirmedBy.contains(member.memberIdHex)) {
          continue;
        }
        try {
          await _sendToGroupMember(
            group,
            member,
            announcement.payload,
            activePeer,
            messageIdHex: '$_mailboxAckPrefix${announcement.key}',
            isRotation: true,
          );
        } catch (e) {
          RpLog.info(
            'RedPandaLightClient: mailbox update for member '
            '${member.memberIdHex} not sent: $e',
          );
        }
      }
    }
    _completeAnnouncement(group);
  }

  static const String _mailboxAckPrefix = 'mailbox:';

  /// The R-ACK of a rotation box names the record the box is of.
  static const String _rotationAckPrefix = 'rotation:';

  /// Submissions of a rotation box that cannot ask for an R-ACK.
  static const int maxUnconfirmedRotationSends = 3;

  /// Answers the changed mailbox of [memberIdHex] with the own one, to that
  /// member only: it may have missed the own announcement. A new message, as
  /// an earlier one may be used up on that side.
  Future<void> _replyGroupMailbox(_GroupState group, String memberIdHex) async {
    final mailbox = _preferredGroupMailbox(group);
    if (mailbox == null || group.ledger.isOut) return;
    final payload = await _encryptMailboxUpdate(group, mailbox);
    final activePeer = _sendablePeers.firstOrNull;
    final member = group.members
        .where((m) => m.memberIdHex == memberIdHex)
        .firstOrNull;
    if (activePeer == null || member == null) return;
    await _sendToGroupMember(group, member, payload, activePeer);
  }

  /// Switches the own member entry once every other member with a mailbox
  /// has confirmed the announcement.
  void _completeAnnouncement(_GroupState group) {
    final announcement = group.announcement;
    if (announcement == null) return;
    // A rotation since then has sent the old entry again.
    if (!announcement.key.startsWith('${group.session.epoch}:')) return;
    final open = group.members.any(
      (m) =>
          m.memberIdHex != group.myMemberIdHex &&
          m.ohId != null &&
          !announcement.confirmedBy.contains(m.memberIdHex),
    );
    if (open) return;
    group.ledger.setOwnMailbox(announcement.ohId, announcement.ohEndpoint);
    group.announcement = null;
    _emitGroupState(group);
  }

  /// An expired derived mailbox is replaced once its host has not answered
  /// for this long ...
  static const Duration expiredHostGrace = Duration(minutes: 10);

  /// ... or has refused to renew it for this long.
  static const Duration expiredRefusalGrace = Duration(minutes: 60);

  /// Shorter for one that was expired already when it was restored: an app
  /// session may be shorter than [expiredHostGrace].
  static const Duration restoredExpiredHostGrace = Duration(minutes: 1);

  /// Ids (hex) of those, until an OK renewal.
  final Set<String> _expiredAtRestore = {};

  /// An expired mailbox of an earlier app version is removed once its host has
  /// not answered for this long.
  static const Duration expiredEarlierHostGrace = Duration(hours: 24);

  /// Mailbox id (hex) → since when its host does not answer while another node
  /// is connected ([_elapsed]).
  final Map<String, Duration> _silentSince = {};

  /// Mailbox id (hex) → first renewal sent since it expired that no OK has
  /// followed yet, whether refused, unanswered or unreadable ([_elapsed]).
  final Map<String, Duration> _refusedSince = {};

  /// Hosts that left a renewal of the current sweep unanswered.
  final Set<String?> _silentInSweep = {};

  static bool _isExpired(OHRegistration oh) =>
      oh.expiresAtMs <= DateTime.now().millisecondsSinceEpoch;

  bool _isOlder(Duration? since, Duration age) =>
      since != null && _elapsed() - since >= age;

  /// A fetch or renewal of [oh] did not get through to its host.
  void _noteSilent(OHRegistration oh) {
    if (_givenUp[oh] == true) return;
    final key = _hexEncode(oh.ohId);
    final hosts = _hostAddresses(oh.serverEndpoint);
    if (_sendablePeers.any((p) => !hosts.contains(p.address))) {
      _silentSince.putIfAbsent(key, _elapsed);
    } else {
      _silentSince.remove(key); // may be our own outage
    }
  }

  /// Whether the top-up is to put another mailbox in the place of [oh].
  bool _isReplaceable(OHRegistration oh) {
    if (!oh.isDerived || !_isExpired(oh)) return false;
    final key = _hexEncode(oh.ohId);
    final hostGrace = _expiredAtRestore.contains(key)
        ? restoredExpiredHostGrace
        : expiredHostGrace;
    return _isOlder(_silentSince[key], hostGrace) ||
        _isOlder(_refusedSince[key], expiredRefusalGrace);
  }

  /// Whether the sweep may still put a new mailbox in the place of [oh]; a
  /// failover of its channel goes first.
  bool _stillToReplace(OHRegistration oh) =>
      !_failoversInProgress.contains(oh.channelId) && _isReplaceable(oh);

  /// One expired mailbox of the sweep. A derived one is only renewed here; it
  /// goes when the top-up has a confirmed replacement ([_isReplaceable]). One
  /// of an earlier app version goes when its host is gone for good.
  Future<void> _settleExpired(OHRegistration oh) async {
    if (_sendablePeers.isEmpty) {
      // Our own outage: neither grace period runs through it.
      _silentSince.remove(_hexEncode(oh.ohId));
      _refusedSince.remove(_hexEncode(oh.ohId));
    } else if (!oh.isDerived) {
      // A refused clock says nothing about the expiry.
      if (!_clockRefused &&
          _isOlder(
            _silentSince[_hexEncode(oh.ohId)],
            expiredEarlierHostGrace,
          )) {
        _dropOwnHandle(oh, 'expired');
      }
    } else if (_silentInSweep.contains(oh.serverEndpoint)) {
      _noteSilent(oh);
    } else {
      final nodeId = _hostNodeId(oh.serverEndpoint);
      await _renewAndReport(oh, (result) {
        if (result != 'no_response') return;
        _silentInSweep.add(oh.serverEndpoint);
        // Nor is it asked for a new mailbox in this sweep.
        if (nodeId != null) _refusedInSweep.add(nodeId);
      });
    }
  }

  final Set<String> _announcedAfterSwitch = {};

  @override
  Future<void> ensureOhRedundancy(String channelId) async {
    // Only 1:1 channels with a live ratchet get a multi-OH announce path;
    // group mailboxes (MS08) are out of scope for T42.
    if (_groups.containsKey(channelId)) return;
    if (_ratchetSessions[channelId] == null) return;
    if (_restorePending) return;
    final removals = _unregistrations[channelId];
    // A node that refused during this sweep (or this call) is left out.
    final since = _redundancySweepInProgress ? _lastRedundancySweep! : _now();
    final refused = _redundancySweepInProgress ? _refusedInSweep : <String>{};

    List<OHRegistration> counted() => [
      for (final oh in _registeredOHs)
        if (oh.channelId == channelId &&
            oh.isDerived &&
            oh.serverEndpoint != null &&
            !_isReplaceable(oh))
          oh,
    ];
    var own = counted();
    // Mailboxes of both protocols: after a change back the contact may hold
    // the other ones only, and a full set would not announce anything.
    if (own.isNotEmpty &&
        _inactiveOHs.any((oh) => oh.channelId == channelId) &&
        _announcedAfterSwitch.add(channelId)) {
      // the poll loop sends it
      _queueOwnOhAnnounce(channelId);
    }
    final movesFromPrevious =
        own.isEmpty &&
        _registeredOHs.any((oh) => oh.channelId == channelId && !oh.isDerived);
    // Disjointness is by NODE IDENTITY, not just address (T42): the same Full
    // Node can appear under more than one address during a flaky reconnect,
    // and must never be mistaken for a second, redundant node — otherwise the
    // top-up spuriously registers a second mailbox on the SAME node (observed
    // in the single-node emulator gate). Endpoints AND node ids already
    // hosting one of our OHs are excluded.
    final usedEndpoints = <String>{
      for (final oh in own) ..._hostAddresses(oh.serverEndpoint),
    };
    final usedNodeIds = <String>{
      for (final oh in own)
        if (oh.serverEndpoint != null &&
            _livePeerFor(oh.serverEndpoint!)?.discoveredNodeId != null)
          _livePeerFor(oh.serverEndpoint!)!.discoveredNodeId!,
    };
    // Without a known node id for at least one existing OH host we cannot
    // prove a candidate is a DIFFERENT node — defer to a later cycle (node ids
    // are learned right after the handshake, so the next chat-open retries).
    if (own.isNotEmpty && usedNodeIds.isEmpty) return;
    // A replacement goes to another node than the mailbox it replaces.
    for (final oh in _registeredOHs) {
      if (oh.channelId != channelId || !_isReplaceable(oh)) continue;
      usedEndpoints.addAll(_hostAddresses(oh.serverEndpoint));
      final nodeId = _hostNodeId(oh.serverEndpoint);
      if (nodeId != null) usedNodeIds.add(nodeId);
    }

    var changed = false;
    while (own.length < ohRedundancy &&
        _unregistrations[channelId] == removals) {
      // A disjoint node must be verified, on a new address AND expose a new,
      // KNOWN node id. When none exists (e.g. the single-node gate) redundancy
      // gracefully degrades to the single reachable mailbox.
      final skipped = {
        ...usedNodeIds,
        ..._nodesRefusingSince(since),
        ...refused,
      };
      final hasDisjoint = _sendablePeers.any(
        (p) =>
            !usedEndpoints.contains(p.address) &&
            _nodeIdOf(p) != null &&
            !skipped.contains(p.discoveredNodeId),
      );
      if (!hasDisjoint) break;
      final replaced = _registeredOHs
          .where((oh) => oh.channelId == channelId && _isReplaceable(oh))
          .firstOrNull;
      final OHRegistration extra;
      try {
        extra = await registerOutboundHandle(
          channelId: channelId,
          excludeEndpoints: usedEndpoints,
          excludeNodeIds: skipped,
          diagPurpose: 'redundancy',
          refusedNodes: refused,
          replaces: replaced,
          takeOverIf: replaced == null ? null : () => _stillToReplace(replaced),
        );
      } on RateLimitException {
        continue; // the next node; this one again on a later sweep
      } on RegistrationRejectedException catch (e) {
        RpLog.info(
          'RedPandaLightClient: OH top-up for channel $channelId refused: $e',
        );
        continue;
      }
      if (!_registeredOHs.contains(extra)) break; // no longer wanted
      final endpoint = extra.serverEndpoint;
      final nodeId = endpoint == null
          ? null
          : _peers[endpoint]?.discoveredNodeId;
      // A replacement stays: the mailbox it replaced is gone already.
      if (replaced == null &&
          (endpoint == null ||
              usedEndpoints.contains(endpoint) ||
              nodeId == null ||
              usedNodeIds.contains(nodeId))) {
        // Never reached a genuinely fresh node — roll back and stop.
        _registeredOHs.remove(extra);
        break;
      }
      if (endpoint != null) usedEndpoints.add(endpoint);
      if (nodeId != null) usedNodeIds.add(nodeId);
      own = counted();
      changed = true;
    }
    if (!changed || _unregistrations[channelId] != removals) return;
    if (movesFromPrevious) {
      RpLog.info(
        'RedPandaLightClient: channel $channelId moved to new mailboxes',
      );
    }
    // Announce the enlarged set to the partner so their deposits fan out.
    _queueOwnOhAnnounce(channelId);
    try {
      await _sendPendingOhUpdate(channelId);
    } catch (e) {
      RpLog.info(
        'RedPandaLightClient: initial oh_update announce for channel '
        '$channelId failed (will retry on the poll loop): $e',
      );
    }
  }

  /// Sends the queued `oh_update` announce for [channelId] to the partner's
  /// mailbox — ratchet-encrypted like any regular message and, since T45, over
  /// GARLIC like any other deposit (never a direct FlaschenpostPut; binding
  /// user decision 2026-07-20). It is deposited into EVERY known counterpart OH (one
  /// hop-disjoint route each) and re-sent on the poll loop over fresh hops
  /// (the [_PendingOhUpdate.remainingSends] budget), so a single dead relay
  /// hop cannot swallow the one message the channel's healing depends on — the
  /// robustness that used to come from the direct deposit now comes from the
  /// budgeted re-send over fresh hops plus the R-ACK-fed scorer steering away
  /// from a bad hop. In a degenerate net the route falls back to the connected
  /// node itself. Each attempt re-encrypts with a fresh message key but keeps
  /// the SAME message id, so the partner applies the first copy and ignores
  /// the duplicates.
  Future<void> _sendPendingOhUpdate(String channelId) async {
    // One send per channel at a time: the poll loop, the failover, the
    // redundancy top-up and both counterpart adoptions all trigger this, and
    // concurrent calls would burn the re-send budget in one burst over the
    // same moment instead of spreading it over fresh hops on later cycles.
    // A call that arrives while a send is in flight is remembered; it runs
    // afterwards only if a NEWER announce has been queued meanwhile.
    if (!_ohUpdateSendsInFlight.add(channelId)) {
      _ohUpdateSendRequested.add(channelId);
      return;
    }
    _PendingOhUpdate? handled;
    try {
      handled = _pendingOhUpdates[channelId];
      await _sendPendingOhUpdateOnce(channelId);
    } finally {
      _ohUpdateSendsInFlight.remove(channelId);
    }
    if (_ohUpdateSendRequested.remove(channelId)) {
      final current = _pendingOhUpdates[channelId];
      if (current != null && !identical(current, handled)) {
        await _sendPendingOhUpdate(channelId);
      }
    }
  }

  final Set<String> _ohUpdateSendsInFlight = {};
  final Set<String> _ohUpdateSendRequested = {};

  Future<void> _sendPendingOhUpdateOnce(String channelId) async {
    final pending = _pendingOhUpdates[channelId];
    if (pending == null) return;
    final removals = _unregistrations[channelId];
    final sessionFuture = _ratchetSessions[channelId];
    if (sessionFuture == null) {
      // The channel has no ratchet session any more (disconnect/reset) —
      // nothing could ever encrypt the announce; drop the stale entry.
      if (identical(_pendingOhUpdates[channelId], pending)) {
        _pendingOhUpdates.remove(channelId);
      }
      return;
    }
    final targets = _channelCounterpartOhSet[channelId];
    if (targets == null || targets.isEmpty) {
      // T161: no counterpart mailbox known YET — the normal state of a
      // joiner between the redundancy top-up and the rendezvous answer. Keep
      // the announce (budget untouched): adopting a counterpart set sends it
      // (rendezvous: [_handleRecordLookupAnswer]; in-band:
      // [_handleCounterpartOhUpdate]), and the poll loop retries it. Dropping
      // it here left the creator without the joiner's mailboxes.
      return;
    }
    final activePeer = _sendablePeers.firstOrNull;
    if (activePeer == null) return; // retry on the next poll cycle

    final message = ChannelMessage(
      messageId: pending.messageId,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      content: '',
      ohUpdate: Uint8List.fromList(utf8.encode(pending.descriptorsJson)),
    );
    final session = await sessionFuture;
    final payload = await _batches.whenStored(
      channelId,
      () => session.encrypt(message, channelId),
    );
    if (_unregistrations[channelId] != removals) return;
    _emitRatchetState(channelId, session);

    // T45/T47d: deposit the announce into EVERY known counterpart OH over garlic (one
    // hop-disjoint route each), with the primary route requesting an R-ACK.
    // The stable message id lets the partner deduplicate the copies.
    final validTargets = targets
        .where((t) => t.ohId.length == GarlicHop.nodeIdLength)
        .toList(growable: false);
    if (validTargets.isEmpty) {
      // The counterpart OH set is (transiently) all-malformed — keep the announce
      // pending and retry on the next poll cycle rather than dropping it and
      // permanently suppressing the channel's healing.
      return;
    }
    final bool reachable;
    try {
      reachable = await _depositViaGarlicToAll(
        activePeer,
        validTargets,
        payload,
        channelId,
        messageIdHex: _hexEncode(pending.messageId),
      );
    } catch (e) {
      RpLog.info(
        'RedPandaLightClient: oh_update announce for channel $channelId '
        'failed (will retry on the poll loop): $e',
      );
      return; // budget unchanged — retry on the next poll cycle
    }
    // T234: an attempt that cannot arrive costs no budget. Bounded, because
    // every attempt advances the ratchet.
    if (!reachable && pending.freeSends > 0) {
      pending.freeSends--;
      return;
    }
    pending.remainingSends--;
    // Remove only THIS announce: a newer one queued while this send was in
    // flight replaces it in the map and must survive.
    if (pending.remainingSends <= 0 &&
        identical(_pendingOhUpdates[channelId], pending)) {
      _pendingOhUpdates.remove(channelId);
    }
  }

  /// Applies a fetched in-band `oh_update` (T21): the partner moved their
  /// mailbox. Authenticity is the ratchet decryption that already happened —
  /// only the partner holds the message keys. Duplicates (the announce is
  /// sent multiple times) are ignored.
  ///
  /// Returns why the update was dropped, or null when it was applied (or a
  /// duplicate) — diagnostics only (T180).
  String? _handleCounterpartOhUpdate(
    String channelId,
    Uint8List ohUpdateBytes,
  ) {
    // T42: the payload is a JSON ARRAY of OHDescriptor maps (breaking change,
    // no pre-T42 compatibility) — the partner's full current mailbox set.
    List<OHDescriptor> descriptors;
    try {
      final decoded = jsonDecode(utf8.decode(ohUpdateBytes));
      if (decoded is! List) {
        throw const FormatException('oh_update payload is not a JSON array');
      }
      descriptors = [
        for (final entry in decoded)
          OHDescriptor.fromJsonMap(entry as Map<String, dynamic>),
      ];
    } catch (e) {
      RpLog.info(
        'RedPandaLightClient: dropping unreadable oh_update for channel '
        '$channelId: $e',
      );
      return 'unreadable_oh_update';
    }
    if (descriptors.isEmpty) return 'empty_oh_update';
    descriptors = _contactMailboxes(descriptors);
    if (descriptors.isEmpty) return 'other_protocol_oh_update';
    final changed = _replaceCounterpartOhSet(channelId, descriptors);
    if (!changed) return null; // duplicate announce
    RpLog.info(
      'RedPandaLightClient: channel $channelId counterpart mailbox set updated to '
      '${descriptors.length} OH(s) (in-band oh_update)',
    );
    _emitCounterpartOhUpdate(channelId, descriptors);
    // T161: an announce of our own that waited for a counterpart mailbox can
    // go out now (the poll loop would send it too, one cycle later).
    if (_pendingOhUpdates.containsKey(channelId)) {
      unawaited(
        _sendPendingOhUpdate(channelId).catchError((Object e) {
          RpLog.info(
            'RedPandaLightClient: oh_update announce for $channelId failed '
            '(will retry on the poll loop): $e',
          );
        }),
      );
    }
    // T160: the counterpart exists, but our merge state has no entry of it —
    // the creator's situation after the joiner's first announce. Read the
    // record once so our next publish carries the joiner's entry instead of
    // erasing it (and the read-repair restores ours should the joiner's
    // publish have replaced it). Throttled like any recovery lookup.
    if (_rendezvous.knows(channelId) &&
        !_rendezvous.knowsCounterpartEntry(channelId)) {
      unawaited(_sendRendezvousLookup(channelId));
    }
    return null;
  }

  /// Publishes a counterpart-OH-set change to the app layer (persists the new
  /// deposit fan-out set). Shared by the in-band `oh_update` path and T44
  /// rendezvous recovery.
  void _emitCounterpartOhUpdate(
    String channelId,
    List<OHDescriptor> descriptors,
  ) {
    _stopPairingLookups(channelId); // T160: the counterpart is known
    _emitState(
      CounterpartOhUpdate(channelId: channelId, descriptors: descriptors),
    );
  }

  /// Re-registers [oh] with the same id and keypair to extend its TTL.
  /// On success, updates [OHRegistration.expiresAtMs] and emits an
  /// [OhMailboxUpdate] so the app layer can persist the new expiry.
  /// Returns true if the Full Node confirmed the renewal.
  Future<bool> renewOutboundHandle(OHRegistration oh) => _renewAndReport(oh);

  Future<bool> _renewAndReport(
    OHRegistration oh, [
    void Function(String result)? outcome,
  ]) async {
    // T234: a mailbox of an earlier app version only runs out (the guard sits
    // here because the renewal timer, NOT_FOUND and Notify all lead here).
    if (!oh.isDerived || _givenUp[oh] == true) return false;
    var result = 'error';
    try {
      final ok = await _renewOutboundHandle(oh, (r) => result = r);
      return ok;
    } finally {
      _diagOhEvent(DiagEvt.ohRenew, oh, result);
      outcome?.call(result);
    }
  }

  /// `oh.renew` / `oh.subscribe` with the handle's identifiers.
  void _diagOhEvent(String name, OHRegistration oh, String result) {
    if (!RpDiag.enabled) return;
    RpDiag.emit(name, {
      DiagKey.result: result,
      DiagKey.host: oh.serverEndpoint,
      DiagKey.mailbox: _hexEncode(oh.ohId),
      DiagKey.channel: oh.channelId,
    });
  }

  Future<bool> _renewOutboundHandle(
    OHRegistration oh,
    void Function(String result) diagResult,
  ) async {
    final wasExpired = _isExpired(oh);
    final activePeer = _mailboxPeer(oh, 'renewOutboundHandle()');
    if (activePeer == null) {
      _noteSilent(oh);
      // _peerForHandle already logged the disconnected-host case.
      diagResult('host_not_connected');
      return false;
    }

    final nodeId = _nodeIdOf(activePeer);
    if (nodeId == null) {
      _noteSilent(oh);
      diagResult('host_unknown');
      return false;
    }

    final now = DateTime.now();
    final expiresAt = now.add(const Duration(days: 7));
    final host = activePeer.identity;
    final request = await _buildRegisterRequest(
      oh.ohId,
      oh.keypair,
      now,
      expiresAt,
      nodeId: nodeId,
      host: host,
    );
    // Given up while signing: not to be extended on the node.
    if (_givenUp[oh] == true) return false;
    if (!_stillSendable(activePeer, host)) {
      _noteSilent(oh);
      diagResult('host_not_connected');
      return false;
    }

    // Await the RegisterOhResponse (151); FIFO-matched so a concurrent
    // registration cannot clobber this renewal's completer.
    final responses = _responsesOf(activePeer).registers;
    final completer = responses.register();

    activePeer.sendCommand(
      _cmdOutboundRegisterOhReq,
      Uint8List.fromList(request.writeToBuffer()),
    );

    final key = _hexEncode(oh.ohId);
    // Until an OK, whatever comes instead.
    if (wasExpired) _refusedSince.putIfAbsent(key, _elapsed);

    final List<int> responseBytes;
    try {
      responseBytes = await completer.future.timeout(ohResponseTimeout);
    } on TimeoutException {
      unawaited(_forceReconnect(activePeer, 'renewal'));
      RpLog.info('RedPandaLightClient: renewOutboundHandle() timed out');
      _noteSilent(oh);
      diagResult('no_response');
      return false;
    }

    final response = _readAnswer(
      activePeer,
      RegisterOhResponse.fromBuffer,
      responseBytes,
    );
    if (response == null) {
      diagResult('unreadable_answer');
      return false;
    }
    _noteNodeAnswer(activePeer, response.status);
    if (_givenUp[oh] == true) return false;
    _silentSince.remove(key);
    if (response.status == Status.RATE_LIMIT) {
      // MS02b: max 5 registrations/min per connection. The renewal timer
      // fires every 5 minutes, so simply failing this cycle is backoff enough.
      RpLog.info('RedPandaLightClient: renewOutboundHandle() rate-limited');
      diagResult('rate_limited');
      return false;
    }
    if (response.status != Status.OK) {
      RpLog.info(
        'RedPandaLightClient: renewOutboundHandle() non-OK status: ${response.status}',
      );
      diagResult('status ${response.status}');
      _noteRefused(oh, response.status, _renewalRefusalCounts);
      return false;
    }
    diagResult('ok');
    _renewalRefusalCounts.remove(key);
    _refusedSince.remove(key);
    _expiredAtRestore.remove(key);
    // The node may have created an expired mailbox anew (numbering from 1).
    if (wasExpired) oh.lastCursor = 0;

    oh.expiresAtMs = _grantedExpiry(response, expiresAt.millisecondsSinceEpoch);
    _emitState(
      OhMailboxUpdate(
        ohId: oh.ohId,
        channelId: oh.channelId,
        lastCursor: oh.lastCursor,
        expiresAtMs: oh.expiresAtMs,
      ),
    );
    // T38: (re-)subscribe for Notify after every confirmed renewal. This
    // covers the renewal timer, reregisterLostHandle (which renews with the
    // same id) and heals subscriptions lost to a partial host reconnect —
    // re-subscribe is idempotent on the node.
    _enqueueSubscribe(oh);
    return true;
  }

  /// Checks all registered OHs and renews those expiring within
  /// [renewalThreshold]. Failures are retried on the next cycle.
  /// Overlapping invocations are skipped.
  Future<void> checkAndRenewExpiringHandles() async {
    if (_renewalInProgress) return;
    _renewalInProgress = true;
    try {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      // A host that did not answer is asked once per pass.
      final silent = <String?>{};
      for (final oh in List.of(_registeredOHs)) {
        if (oh.expiresAtMs - nowMs < renewalThreshold.inMilliseconds &&
            !silent.contains(oh.serverEndpoint)) {
          try {
            await _renewAndReport(oh, (result) {
              if (result == 'no_response') silent.add(oh.serverEndpoint);
            });
          } catch (e) {
            RpLog.debug('RedPandaLightClient: OH renewal error: $e');
          }
        }
      }
    } finally {
      _renewalInProgress = false;
    }
  }

  /// Fetches one batch from [oh]'s mailbox. Calls on one client instance run
  /// one after the other, whatever mailbox they target (T212). The response
  /// (153) carries no request id and is matched per connection; a connection
  /// that left a fetch unanswered is dropped (see [_forceReconnect]), so a
  /// late response is not matched to a later call. The response timeout of a
  /// call starts when its request is sent, not while it waits for its turn.
  /// An error of one call reaches only its own caller; the next call runs
  /// regardless. A call that gets its turn after [disconnect] returns no
  /// items and sends nothing.
  @override
  Future<List<DecryptedMessage>> fetchMessages(OHRegistration oh) {
    final result = _fetchTail.then((_) async {
      if (_batches.isBlocked(oh.channelId)) return <DecryptedMessage>[];
      final group = _groups[oh.channelId];
      final requests = group?.requests ?? 0;
      final oks = group?.fetchOks;
      final messages = await _fetchMessagesInTurn(oh);
      if (group != null &&
          group.fetchOks != oks &&
          !_isGone(group) &&
          _isGroupInbox(group, oh)) {
        group.fetched = requests;
        // The batch is off the node: nothing here may take it from the caller.
        try {
          if (group.ledger.fetched()) _emitGroupState(group);
          await _workGroupIntents(group);
        } catch (e) {
          RpLog.info(
            'RedPandaLightClient: group ${group.groupId} not changed: $e',
          );
        }
      }
      return messages;
    });
    _fetchTail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// Tail of the [fetchMessages] chain (T212). Nothing awaited inside a
  /// fetch calls [fetchMessages] again — the poll cycle that calls it runs
  /// from timers only — so the chain cannot wait on itself.
  Future<void> _fetchTail = Future.value();

  Future<List<DecryptedMessage>> _fetchMessagesInTurn(OHRegistration oh) async {
    if (_disconnected || _givenUp[oh] == true) return [];
    // Also a removal which did not find the mailbox here counts.
    final removals = _unregistrations[oh.channelId];
    bool gone() =>
        _givenUp[oh] == true || _unregistrations[oh.channelId] != removals;
    // Phase telemetry (T27): durations only, logged at the end.
    final fetchStarted = DateTime.now();
    Duration sinceStart() => DateTime.now().difference(fetchStarted);
    var signedAt = Duration.zero;
    var respondedAt = Duration.zero;

    final random = Random.secure();
    final nonce = Uint8List.fromList(
      List<int>.generate(16, (_) => random.nextInt(256)),
    );
    final now = DateTime.now();
    final state = _fetchesOf(oh);
    // Its items could not be read yet; see [_fetchKeyed].
    final keylessUntil = state.keylessUntil;
    if (keylessUntil != null &&
        _elapsed() < keylessUntil &&
        !_groups.containsKey(oh.channelId) &&
        !_channelEncryptionKeys.containsKey(oh.channelId)) {
      return [];
    }
    final endpoint = oh.serverEndpoint;
    final knownHost = endpoint == null ? null : _livePeerFor(endpoint);
    final limit =
        knownHost != null && _hostFetches.containsKey(_hostKey(knownHost))
        ? min(state.batch, reducedFetchBatchLimit)
        : state.batch;

    // Where a request counts for one node only, the peer is picked first.
    final signsForNode = _mailboxRequests.signsForNode;
    final picked = signsForNode ? _mailboxPeer(oh, 'fetchMessages()') : null;
    final host = picked?.identity;
    final request = signsForNode && picked == null
        ? null
        : await _mailboxRequests.fetch(
            oh,
            limit: limit,
            now: now,
            nonce: nonce,
            host: host,
          );
    // Given up while signing: not to be fetched.
    if (_givenUp[oh] == true) return [];
    signedAt = sinceStart();

    // The fetch must go to the node hosting this handle's mailbox.
    final activePeer = !signsForNode
        ? _peerForHandle(oh, 'fetchMessages()')
        : picked != null && _stillSendable(picked, host)
        ? picked
        : null;

    if (activePeer == null) {
      RpLog.info(
        'RedPandaLightClient: fetchMessages() no active peer available',
      );
      _emitFetchStatus(
        oh,
        false,
        oh.serverEndpoint == null
            ? 'no active peer'
            : 'host node not connected',
      );
      if (oh.serverEndpoint != null) {
        if (_isRedialing(oh)) {
          _fetchWhenHostIsBack(oh);
        } else {
          _noteHostUnreachable(oh, 'host node not connected');
        }
      }
      return [];
    }

    // T233: pauses in asking, after fetches that went unanswered.
    final hostKey = _hostKey(activePeer);
    final pausedHost = _hostFetches[hostKey];
    if (pausedHost != null && pausedHost.isPaused(_elapsed())) {
      // A skipped fetch counts towards the failover once per unanswered
      // fetch of the host, but it never gives a mailbox up: the count that
      // would is taken only from asking that mailbox itself. A mailbox that
      // reached the count stays skipped once it was asked itself.
      final counts = state.countedFetch != pausedHost.latest;
      final failures = _fetchFailureCounts[_hexEncode(oh.ohId)] ?? 0;
      if (!counts ||
          (failures >= failoverFetchFailureThreshold && state.count > 0) ||
          failures < failoverFetchFailureThreshold - 1 ||
          !_canFailOver(oh)) {
        _emitFetchStatus(oh, false, 'host node not answering');
        if (counts && oh.serverEndpoint != null) {
          state.countedFetch = pausedHost.latest;
          _noteHostUnreachable(oh, 'host node not answering');
        }
        return [];
      }
    }
    if (state.isPaused(_elapsed())) return [];

    // Register for command 153 (OUTBOUND_FETCH_RES) before sending
    final completer = _responsesOf(activePeer).fetches.register();

    final buffer = request!.writeToBuffer();
    RpLog.debug(
      'RedPandaLightClient: fetchMessages() serialized ${buffer.length} bytes',
    );
    activePeer.sendCommand(_cmdOutboundFetchReq, Uint8List.fromList(buffer));

    // Await the response
    final List<int> responseBytes;
    try {
      responseBytes = await completer.future.timeout(fetchResponseTimeout);
    } on TimeoutException {
      if (_disconnected) return [];
      // The connection may also have gone while we waited.
      final closed = activePeer.isDisconnected;
      RpLog.info(
        'RedPandaLightClient: fetchMessages() '
        '${closed ? 'lost its connection' : 'timed out'} waiting for response',
      );
      _emitFetchStatus(oh, false, 'timeout');
      if (closed && _isRedialing(oh)) {
        _fetchWhenHostIsBack(oh);
      } else if (oh.serverEndpoint != null) {
        _noteHostUnreachable(oh, 'timeout');
      }
      if (!closed) {
        state.batch = limit > reducedFetchBatchLimit
            ? reducedFetchBatchLimit
            : 1;
        // A node that was silent before says nothing about the size.
        if (state.count == 0 && !_hostFetches.containsKey(hostKey)) {
          state.ceiling = limit;
          state.ceilingUntil = _elapsed() + _MailboxFetches.ceilingLifetime;
        }
        // A mailbox that was left unanswered twice before does not start a
        // count for its node: several such mailboxes of a node that answers
        // others would pause them all once their pauses end together.
        final host = state.count < 2
            ? _hostFetches[hostKey] ??= _Unanswered()
            : _hostFetches[hostKey];
        state.countedFetch = ++_unansweredFetches;
        host?.note(_elapsed(), _Unanswered.hostPauseCap);
        host?.latest = state.countedFetch;
        // While the whole host is silent the mailbox is not the odd one out:
        // it is asked again as soon as the host would be.
        state.note(
          _elapsed(),
          host != null && host.count >= _Unanswered.threshold
              ? _Unanswered.hostPauseCap
              : _Unanswered.mailboxPauseCap,
        );
        // A short first pause, so that a node has some time to come back.
        if (state.count == 2) {
          state.pauseFor(_elapsed(), _MailboxFetches.secondTimeoutPause);
        }
        // Counted, but no pause: this connection predates opening the app.
        if (_openedBeforeResume[activePeer] ?? false) {
          host?.resume();
          state.resume();
        }
        // Asked again soon after the reconnect, unless that has to wait.
        if (!state.isPaused(_elapsed()) &&
            !(host?.isPaused(_elapsed()) ?? false)) {
          state.awaitsHost = true;
        }
        // Fire and forget: the caller already waited a full
        // fetchResponseTimeout — the redial must not extend that further.
        unawaited(_forceReconnect(activePeer, 'fetch'));
      }
      return [];
    }
    _hostFetches.remove(hostKey);
    state.answered();
    final doubled = min(fetchBatchLimit, limit * 2);
    state.batch = doubled >= state.ceiling && _elapsed() < state.ceilingUntil
        ? limit
        : doubled;

    if (_givenUp[oh] == true) return [];

    // Parse FetchResponse protobuf
    final response = _readAnswer(
      activePeer,
      FetchResponse.fromBuffer,
      responseBytes,
    );
    if (response == null) {
      _emitFetchStatus(oh, false, 'unreadable answer');
      return [];
    }
    // A protocol-24 node sends no more items than asked for.
    if (activePeer.protocol24 && response.items.length > limit) {
      _emitFetchStatus(oh, false, 'oversized answer');
      return [];
    }
    respondedAt = sinceStart();
    _silentSince.remove(_hexEncode(oh.ohId));
    _noteClockAnswer(response.status);
    RpLog.debug(
      'RedPandaLightClient: fetchMessages() status=${response.status} items=${response.items.length}',
    );

    if (response.status != Status.OK) {
      RpLog.info(
        'RedPandaLightClient: fetchMessages() non-OK status: ${response.status}',
      );
      _emitFetchStatus(oh, false, 'status ${response.status}');
      // The host responded — it is alive, whatever it said (T21).
      if (_fetchFailureCounts.remove(_hexEncode(oh.ohId)) != null) {
        _failoversPutOff.remove(oh.channelId);
      }
      if (!oh.isDerived) {
        _noteEarlierRefused(oh, response.status);
      } else if (response.status == Status.NOT_FOUND) {
        unawaited(reregisterLostHandle(oh));
      } else {
        _noteRefused(oh, response.status, _refusalCounts);
      }
      return [];
    }

    // Whether more is likely waiting. A node also cuts an answer by length. A
    // protocol-24 node is asked until an answer is empty. Else: a full batch,
    // or an answer of large items, which may have been cut. Except for a full
    // reduced batch the cursor has to rise, or the same items would be asked
    // for again and again.
    final cut = responseBytes.length > cutFetchAnswerBytes;
    final rises = response.nextCursor > request.cursor;
    final more = activePeer.protocol24
        ? response.items.isNotEmpty && rises
        : response.items.length >= limit &&
                  (limit < fetchBatchLimit || rises) ||
              cut && rises;
    // The answer itself says that nothing more waits.
    final drained = activePeer.protocol24
        ? response.items.isEmpty
        : response.items.length < limit && !cut;
    // The node answered OK — the mailbox was checked, regardless of whether
    // the items can be decrypted below.
    _emitFetchStatus(oh, true);
    final unanswered = _fetchFailureCounts.remove(_hexEncode(oh.ohId));
    final refusals = _refusalCounts.remove(_hexEncode(oh.ohId));
    if (unanswered != null || refusals != null) {
      _failoversPutOff.remove(oh.channelId);
    }
    _earlierRefusals.remove(_hexEncode(oh.ohId));

    if (response.mailboxOverflow) {
      RpLog.debug(
        'RedPandaLightClient: mailbox overflow detected for OH '
        '${_hexEncode(oh.ohId)} — older messages may have been lost',
      );
    }

    // Group OHs (MS08) are registered under channelId = groupId and have no
    // channel encryption key — their items dispatch through the group state.
    final group = oh.channelId != null ? _groups[oh.channelId] : null;

    // Look up the channel encryption key for this OH
    final encKey = oh.channelId != null
        ? _channelEncryptionKeys[oh.channelId]
        : null;

    if (group == null && encKey == null) {
      RpLog.info(
        'RedPandaLightClient: fetchMessages() no encryption key for channelId=${oh.channelId}',
      );
      for (final item in response.items) {
        _diagFetchItem(oh, item, _DiagItem()..drop('no_key'));
      }
      // Neither moved past nor acknowledged: they come again with the key.
      if (response.items.isNotEmpty) {
        state.keylessUntil = _elapsed() + _MailboxFetches.keylessPause;
      }
      return [];
    }
    state.keylessUntil = null;

    // Update cursor for next fetch. The next request asks only for items
    // after this cursor, so an item of this batch that fails below is not
    // fetched again — see the ack after the loop.
    final previousCursor = oh.lastCursor;
    // From here to the last report of this fetch, the chat reports one batch.
    final hold = _batches.hold(oh.channelId);
    // Blocked while the answer was out: the cursor stays.
    if (hold is Blocked) return [];
    final batch = hold is OpenBatch ? hold : null;
    final fetchedTo = response.nextCursor.toInt();
    batch?.onRejected(() {
      if (oh.lastCursor == fetchedTo) {
        oh.lastCursor = previousCursor;
      } else if (oh.lastCursor == 0) {
        // Reset meanwhile, as the node made the mailbox anew; the report of
        // that went down with the batch.
        _emitState(
          OhMailboxUpdate(
            ohId: oh.ohId,
            channelId: oh.channelId,
            lastCursor: 0,
            expiresAtMs: oh.expiresAtMs,
          ),
        );
      }
    });
    oh.lastCursor = fetchedTo;

    // Only here: without a key nothing would be read.
    if (!more) {
      state.followUps = 0;
    } else if (state.followUps < maxFetchFollowUps) {
      state.followUps++;
      _fetchSoon(oh);
    }

    final run = _FetchRun(group, encKey, gone);
    try {
      // Decrypt each MailItem. The dedup id and sender timestamp come from the
      // decrypted ChannelMessage (sender-chosen), NOT from the server's
      // MailItem.message_id — the reference node never sets that field.
      // A per-item failure is logged and skipped so one bad item cannot abort
      // the whole batch.
      //
      // Dispatch on the envelope version byte: v4 (MS03b) goes through the
      // channel ratchet; v3 is decrypted with the static K_enc and accepted
      // only for the T20 loopback self-test.
      if (RpDiag.enabled) _diagFetchStats.items += response.items.length;
      for (final item in response.items) {
        if (gone()) break;
        await _processItem(oh, item, run);
      }
      _finishFetch(
        oh,
        run,
        batch,
        nextCursor: response.nextCursor.toInt(),
        itemCount: response.items.length,
        overflow: response.mailboxOverflow,
        previousCursor: previousCursor,
        drainedAtMs: drained ? fetchStarted.millisecondsSinceEpoch : null,
      );
      final total = sinceStart();
      if (response.items.isNotEmpty || total > const Duration(seconds: 3)) {
        // Phase telemetry (T27): where fetch time goes — durations and item
        // counts only, no identifiers.
        RpLog.info(
          'RedPandaLightClient: fetch phases for ${response.items.length} '
          'item(s): sign ${signedAt.inMilliseconds}ms, response '
          '${(respondedAt - signedAt).inMilliseconds}ms, decrypt+dispatch '
          '${(total - respondedAt).inMilliseconds}ms',
        );
      }
    } finally {
      if (batch != null) {
        _batches.release(batch);
        await batch.done;
      }
    }
    // Nothing of a batch which was not stored counts as received.
    return gone() || _batches.isBlocked(oh.channelId) ? [] : run.messages;
  }

  /// A larger item with the version byte of a picture piece is dropped.
  static const int maxPictureItemBytes = 2048;

  /// Applies one mail item of a fetch.
  Future<void> _processItem(
    OHRegistration oh,
    MailItem item,
    _FetchRun run,
  ) async {
    final group = run.group;
    final encKey = run.encKey;
    final messages = run.messages;
    final pairings = run.pairings;
    final ackedMessageIds = run.ackedMessageIds;
    final ackedGroupMessageIds = run.ackedGroupMessageIds;
    // T180: exactly one `fetch.item` per item, emitted once its handler
    // returned (or threw) — see [_DiagItem].
    final diag = _DiagItem();
    try {
      // MS05: a non-empty session tag marks a reverse-garlic reply. It must
      // match an outstanding tag of THIS channel; unknown, already consumed
      // or foreign tags are dropped unread (single-use discipline, master
      // spec MS05, Decision 5 — the server-side dedup only covers 5-minute
      // replays).
      final viaSessionTag = item.sessionTag.isNotEmpty;
      // A picture piece stays sealed: the app holds the key of the picture.
      // Pieces go forward only, so a tagged item is none.
      if (!viaSessionTag &&
          item.payload.isNotEmpty &&
          item.payload[0] == PicturePieces.version) {
        diag.kind = 'picture-piece';
        if (group != null || item.payload.length > maxPictureItemBytes) {
          run.piecesDropped++;
          diag.drop(group != null ? 'picture_in_group' : 'picture_oversize');
          return;
        }
        run.pieces++;
        _emitState(
          PicturePieceReceived(
            conversationId: oh.channelId!,
            bytes: Uint8List.fromList(item.payload),
          ),
        );
        diag.accept();
        return;
      }
      final String? tagHex;
      if (viaSessionTag) {
        tagHex = _hexEncode(item.sessionTag);
        // T44: an outstanding record-lookup ack tag marks this item as a
        // rendezvous `record_lookup` answer (`[1 status][KademliaStore]`),
        // delivered via reverse garlic into our own OH mailbox — never
        // channel-encrypted. Checked ahead of the R-ACK/channel-reply tags.
        final recordLookup = _recordLookupTags.remove(tagHex);
        if (recordLookup != null) {
          _recordLookupTagCreatedAt.remove(tagHex);
          diag.kind = 'lookup-answer';
          await _handleRecordLookupAnswer(
            recordLookup.channelId,
            item.payload,
            askedAtMs: recordLookup.askedAtMs,
            tagHex: tagHex,
          );
          diag.accept();
          return;
        }
        // MS06: an outstanding ack tag marks this item as an R-ACK for one
        // of our sends — a plaintext RoutingAck, never channel-encrypted
        // (master spec MS06, Decision 3: correlation via ack_session_tag).
        final ackEntry = _ackTagStore.consume(tagHex);
        if (ackEntry != null) {
          diag
            ..kind = 'r-ack'
            ..msg = ackEntry.messageIdHex;
          diag.finish(
            _handleRoutingAck(ackEntry, item.payload, tagHex: tagHex),
          );
          return;
        }
        if (group != null) {
          // Groups issue no reply session tags (MS08, Decision 7) — a
          // tagged item that is not an outstanding R-ACK is foreign.
          RpLog.info(
            'RedPandaLightClient: dropping tagged mail item on group OH — '
            'not an outstanding R-ACK',
          );
          diag.drop('tag_not_outstanding_group');
          return;
        }
        final tagChannel = _sessionTagStore.lookup(tagHex);
        if (tagChannel == null || tagChannel != oh.channelId) {
          RpLog.info(
            'RedPandaLightClient: dropping tagged mail item — session tag '
            '${tagChannel == null ? 'unknown or already consumed' : 'belongs to another channel'}',
          );
          diag.drop(
            tagChannel == null
                ? 'session_tag_unknown_or_consumed'
                : 'session_tag_other_channel',
          );
          return;
        }
      } else {
        tagHex = null;
      }
      if (group != null) {
        diag.kind = 'group';
        await _handleGroupItem(group, item, messages, ackedGroupMessageIds);
        diag.accept();
        return;
      }
      try {
        final ChannelMessage channelMessage;
        if (item.payload.isNotEmpty &&
            item.payload[0] == MessageCryptoV4.version) {
          final session = run.session ??= await _ratchetSessions[oh.channelId]!;
          // Set before the call: `decrypt` commits the advanced chain (or
          // drops a used skipped key) once the AEAD tag verifies, before it
          // decodes the plaintext — an item that then fails to decode has
          // still moved the session. Publishing an unchanged session after
          // an authentication failure is harmless.
          run.ratchetAdvanced = true;
          channelMessage = await session.decrypt(item.payload, oh.channelId!);
          // removed meanwhile: nothing of this item is applied
          if (run.gone()) return;
        } else {
          // T20: v3 envelopes are accepted only for the loopback self-test
          // — an untagged item whose message id has a pending loopback
          // entry. It completes the pending test and is swallowed: never a
          // chat message, never channel-ACKed. Every other v3 item is
          // dropped.
          final loopbackMessage = await MessageCryptoV3.decrypt(
            item.payload,
            // Non-null here: group == null implies encKey != null (checked
            // right after the fetch above).
            encKey!,
            oh.channelId!,
          );
          final messageIdHex = _hexEncode(loopbackMessage.messageId);
          final loopback = tagHex == null
              ? _pendingLoopbacks.remove(messageIdHex)
              : null;
          if (loopback == null) {
            // Kind and msg stay at their defaults: the item is not a
            // self-test message and its message id is sender-chosen.
            diag.drop('v3_not_pending_loopback');
            return;
          }
          diag
            ..kind = 'loopback'
            ..msg = messageIdHex;
          if (!loopback.isCompleted) loopback.complete();
          diag.accept();
          return;
        }
        // Consume the tag only for an accepted reply: an item that fails
        // leaves its tag outstanding for a later item carrying the same
        // tag (this item itself is normally not fetched again — the cursor
        // has moved past it), while a replayed ciphertext fails decryption
        // and can never resurrect an already consumed tag.
        if (tagHex != null) {
          _sessionTagStore.consume(tagHex);
          run.garlicStateChanged = true;
        }
        // T20: a v4 message with a pending loopback message id is
        // swallowed like a self-test message: it completes the pending
        // test, never surfaces as a chat message and is never
        // channel-ACKed. Its content is not checked (T212): a v4 chat
        // message with the self-test text is a chat message.
        final loopback = _pendingLoopbacks.remove(
          _hexEncode(channelMessage.messageId),
        );
        if (loopback != null) {
          diag
            ..kind = 'loopback'
            ..msg = _hexEncode(channelMessage.messageId);
          if (!loopback.isCompleted) loopback.complete();
          diag.accept();
          return;
        }
        // Comparing words after pairing: never a chat message, never
        // channel-ACKed.
        if (channelMessage.isPairing) {
          diag
            ..kind = 'pairing'
            ..msg = _hexEncode(channelMessage.messageId);
          final pairing = await PairingMessage.received(
            channelMessage,
            run.session!,
            item.payload,
          );
          if (pairing == null) {
            diag.drop('pairing_refused');
            return;
          }
          if (pairing.nonce != null) run.takeName(channelMessage);
          pairings.add(
            PairingReceived(
              channelId: oh.channelId!,
              commit: pairing.commit,
              nonce: pairing.nonce,
            ),
          );
          diag.accept();
          return;
        }
        // T21: an in-band mailbox failover announcement — apply the new
        // counterpart OH and swallow the item (never a chat message).
        if (channelMessage.isOhUpdate) {
          diag
            ..kind = 'oh-update'
            ..msg = _hexEncode(channelMessage.messageId);
          diag.finish(
            _handleCounterpartOhUpdate(oh.channelId!, channelMessage.ohUpdate!),
          );
          return;
        }
        // MS08: a group handshake rides the 1:1 channel — surface it as an
        // event, never as a chat message.
        if (channelMessage.isGroupHandshake) {
          diag
            ..kind = 'group-handshake'
            ..msg = _hexEncode(channelMessage.messageId);
          _emitGroupHandshake(oh.channelId!, channelMessage.groupHandshake!);
          diag.accept();
          return;
        }
        // A sign: never a chat message, never channel-ACKed. Before the
        // Channel-ACK, which it looks like to an app without signs.
        if (channelMessage.isSign) {
          diag.kind = 'sign';
          _emitState(
            SignReceived(
              conversationId: oh.channelId!,
              id: _hexEncode(channelMessage.messageId),
              receivedAtMs: item.receivedAtMs.toInt(),
              sentAtMs: channelMessage.timestampMs,
              sign: channelMessage.sign!,
            ),
          );
          diag.accept();
          return;
        }
        // A picture report: never a chat message, never channel-ACKed, and
        // to be asked before the Channel-ACK it looks like.
        if (channelMessage.isPictureReport) {
          diag
            ..kind = 'picture-report'
            ..msg = _hexEncode(channelMessage.messageId);
          _emitState(
            PictureReportReceived(
              conversationId: oh.channelId!,
              report: channelMessage.pictureReport!,
            ),
          );
          diag.accept();
          return;
        }
        // MS06: a Channel-ACK confirms the partner received our message —
        // surface it as a status update, never as a chat message.
        if (channelMessage.isChannelAck) {
          diag
            ..kind = 'channel-ack'
            ..msg = _hexEncode(channelMessage.ackMessageId!);
          if (RpDiag.enabled) {
            final ackedHex = _hexEncode(channelMessage.ackMessageId!);
            final sentAt = _diagSentAtMs[ackedHex];
            RpDiag.emit(DiagEvt.ackDelivered, {
              DiagKey.msg: ackedHex,
              DiagKey.channel: oh.channelId,
              DiagKey.latencyMs: sentAt == null
                  ? null
                  : DateTime.now().millisecondsSinceEpoch - sentAt,
              DiagKey.mailbox: _hexEncode(oh.ohId),
            });
          }
          // The contact reads us again.
          _lostSearch.close(oh.channelId!);
          _emitState(
            ChannelAckUpdate(
              channelId: oh.channelId!,
              messageIdHex: _hexEncode(channelMessage.ackMessageId!),
            ),
          );
          diag.accept();
          return;
        }
        diag
          ..kind = 'message'
          ..msg = _hexEncode(channelMessage.messageId);
        if (_storeReplyPath(oh.channelId!, channelMessage.replyPath)) {
          run.garlicStateChanged = true;
        }
        // Nobody sends a name in the opening chain, see [sendsBeyondCode].
        if (!run.session!.isKnownOpening(item.payload)) {
          run.takeName(channelMessage);
        }
        messages.add(
          _incoming(
            channelMessage,
            channelId: oh.channelId,
            viaSessionTag: viaSessionTag,
          ),
        );
        // MS06 (OQ 1): acknowledge on receipt — a Channel-ACK is queued for
        // every accepted regular message and sent after the loop.
        ackedMessageIds.add(Uint8List.fromList(channelMessage.messageId));
        diag.accept();
      } catch (e) {
        RpLog.info('RedPandaLightClient: failed to decrypt mail item: $e');
        diag.drop('processing_failed: $e');
      }
    } finally {
      _diagFetchItem(oh, item, diag);
    }
  }

  /// The app's event for a chat message, however it came in.
  DecryptedMessage _incoming(
    ChannelMessage message, {
    required String? channelId,
    String? senderMemberIdHex,
    bool viaSessionTag = false,
  }) => DecryptedMessage(
    id: _hexEncode(message.messageId),
    body: message.reaction != null
        ? MessageBody(text: '', reaction: message.reaction)
        : MessageBody(
            text: message.content,
            // 1:1 only: a member of a group has no say about pictures.
            picture: senderMemberIdHex == null ? message.picture : null,
            replyTo: message.replyTo == null
                ? null
                : _hexEncode(message.replyTo!),
          ),
    sentAtMs: message.timestampMs,
    channelId: channelId,
    senderMemberIdHex: senderMemberIdHex,
    viaSessionTag: viaSessionTag,
  );

  /// Reports what a fetch changed, and confirms its items once they are
  /// stored: to the partner, to the group, then to the node.
  void _finishFetch(
    OHRegistration oh,
    _FetchRun run,
    OpenBatch? batch, {
    required int nextCursor,
    required int itemCount,
    required bool overflow,
    required int previousCursor,
    required int? drainedAtMs,
  }) {
    final group = run.group;
    // The group or channel may have been removed while its items were
    // processed.
    if (run.gone()) return;
    if (run.ratchetAdvanced && run.session != null) {
      _emitRatchetState(oh.channelId!, run.session!);
    }
    // Before what brought it: the app shows the contact by this name.
    if (run.peerName case final name?) {
      _emitState(ContactNameUpdate(channelId: oh.channelId!, name: name));
    }
    // After the ratchet state: the receiver reads the binding from it.
    if (run.pairings.isNotEmpty || run.pieces > 0) _notePollActivity();
    if (run.pieces > 0 || run.piecesDropped > 0) {
      RpLog.info(
        'RedPandaLightClient: ${run.pieces} picture piece(s) fetched, '
        '${run.piecesDropped} dropped',
      );
    }
    run.pairings.forEach(_emitState);
    if (run.garlicStateChanged) {
      _emitGarlicSession(oh.channelId!);
    }

    void confirm(Set<String> notStored) {
      // MS06 (OQ 1): confirm receipt to the sender — fire-and-forget, a lost
      // ACK only leaves their message at `routed` instead of `delivered`.
      for (final ackedId in run.ackedMessageIds) {
        if (notStored.contains(_hexEncode(ackedId))) continue;
        unawaited(
          _sendChannelAck(oh.channelId!, ackedId).catchError((Object e) {
            RpLog.info('RedPandaLightClient: failed to send channel ack: $e');
          }),
        );
      }
      // MS08 (Decision 13): group channel-ACKs are v5 broadcasts to all
      // members — every member sees who confirmed.
      if (group != null) {
        for (final ackedId in run.ackedGroupMessageIds) {
          if (notStored.contains(_hexEncode(ackedId))) continue;
          unawaited(
            _sendGroupAck(group, ackedId).catchError((Object e) {
              RpLog.info('RedPandaLightClient: failed to send group ack: $e');
            }),
          );
        }
      }

      // Acknowledge the fetched batch so the Full Node can delete it.
      // Fire-and-forget (T27): the ack signs a second request and used to gate
      // delivery — fetched messages reached the app only after it completed.
      // Failures are tolerated: the cursor has already moved past the batch,
      // so later fetches do not hand it out again even though the node still
      // holds the unacknowledged items. They come back when a fetch starts
      // from an older cursor — after a restart that restored a cursor
      // persisted before this fetch (the new one is normally published at the
      // end of it, as `OhMailboxUpdate`; a handle renewal running meanwhile
      // can publish it earlier) — or when the node resets a cursor beyond its
      // last assigned sequence to 0 and hands out everything unacknowledged
      // again. They are then deduplicated by message_id in the app layer.
      // The chain serializes
      // overlapping acks.
      if (itemCount > 0) {
        final ackCursor = nextCursor;
        _ackFetchTail = _ackFetchTail.then(
          (_) => ackFetch(oh, ackCursor)
              .then((ok) {
                if (!ok) {
                  RpLog.info(
                    'RedPandaLightClient: background ackFetch reported failure',
                  );
                }
              })
              .catchError((Object e) {
                RpLog.info(
                  'RedPandaLightClient: background ackFetch failed: $e',
                );
              }),
        );
      }
    }

    if (itemCount > 0 || overflow || oh.lastCursor != previousCursor) {
      _emitState(
        OhMailboxUpdate(
          ohId: oh.ohId,
          channelId: oh.channelId,
          lastCursor: oh.lastCursor,
          expiresAtMs: oh.expiresAtMs,
          mailboxOverflow: overflow,
        ),
      );
    }

    // With an app they are part of the batch; else who asked for the fetch
    // hands them on.
    if (_batches.enabled) run.messages.forEach(_emitState);

    if (drainedAtMs != null && group == null) {
      final drained = MailboxDrained(
        conversationId: oh.channelId!,
        ohId: oh.ohId,
        askedAtMs: drainedAtMs,
      );
      // After the items in their batch. An empty answer has nothing to be
      // stored first: it opens no batch and waits for none.
      if (itemCount > 0) {
        _emitState(drained);
      } else if (!_stateController.isClosed) {
        _stateController.add(drained);
      }
    }
    batch == null ? confirm(const {}) : batch.onStored(confirm);
  }

  /// Emits the `fetch.item` of one mail item (T180). An item whose handler
  /// threw before reaching a verdict counts as dropped.
  void _diagFetchItem(OHRegistration oh, MailItem item, _DiagItem diag) {
    if (!RpDiag.enabled) return;
    RpDiag.emit(DiagEvt.fetchItem, {
      DiagKey.mailbox: _hexEncode(oh.ohId),
      DiagKey.channel: oh.channelId,
      DiagKey.itemHash: RpDiag.hash16(item.payload),
      DiagKey.kind: diag.kind,
      DiagKey.outcome: diag.outcome ?? 'dropped',
      DiagKey.reason: diag.outcome == null ? 'error' : diag.reason,
      DiagKey.sessionTag: item.sessionTag.isEmpty
          ? null
          : _hexEncode(item.sessionTag),
      DiagKey.recvMs: item.receivedAtMs.toInt(),
      DiagKey.msg: diag.msg,
    });
  }

  /// Parses and keeps an incoming reply path (MS05): the freshest unexpired
  /// RGB per channel replaces any older pending one (each message carries a
  /// fresh RGB, so the newest has the longest remaining lifetime). Returns
  /// true when the pending RGB changed.
  bool _storeReplyPath(String channelId, Uint8List? replyPath) {
    if (replyPath == null || replyPath.isEmpty) return false;
    try {
      final rgb = ReverseGarlicBlock.deserialize(replyPath);
      if (!_replyBlockUsable(rgb)) {
        RpLog.info(
          'RedPandaLightClient: ignoring an unusable reply path for '
          'channel $channelId',
        );
        return false;
      }
      _pendingRgbs[channelId] = rgb;
      return true;
    } on FormatException catch (e) {
      RpLog.info(
        'RedPandaLightClient: ignoring unreadable reply path for channel '
        '$channelId: $e',
      );
      return false;
    }
  }

  /// Processes a fetched R-ACK (MS06): scores the involved hops and
  /// forwards the delivery status to the app layer. The arriving R-ACK
  /// proves the forward and return path both worked, so the hops are
  /// credited regardless of the deposit status — the status describes the
  /// recipient's mailbox, not the route.
  ///
  /// Returns why the R-ACK was dropped, or null when it was processed
  /// (diagnostics only, T180).
  String? _handleRoutingAck(
    AckTagEntry entry,
    List<int> payload, {
    String? tagHex,
  }) {
    final RoutingAck ack;
    try {
      ack = RoutingAck.decode(payload);
    } on FormatException catch (e) {
      RpLog.info('RedPandaLightClient: dropping malformed R-ACK: $e');
      return 'malformed_r_ack';
    }
    final latencyMs = (DateTime.now().millisecondsSinceEpoch - entry.sentAtMs)
        .clamp(0, 1 << 31);
    RpDiag.emit(DiagEvt.ackRouted, {
      DiagKey.msg: entry.messageIdHex,
      DiagKey.channel: entry.channelId,
      DiagKey.status: ack.status,
      DiagKey.latencyMs: latencyMs,
      DiagKey.ackTag: tagHex,
    });
    _nodeScorer.recordSuccess(entry.hopNodeIdsHex, latencyMs);
    _emitNodeScores();
    // MS08: the R-ACK of a sealed rotation box confirms its deposit — clear
    // the box from the pending store (Decision 10). The R-ACK of a mailbox
    // announcement (T234) counts for that announcement instead. Neither is a
    // message status, so nothing is forwarded to the app's routing-ack stream.
    if (entry.isRotation) {
      final group = _groups[entry.channelId];
      final memberIdHex = entry.memberIdHex;
      if (group != null &&
          memberIdHex != null &&
          ack.status == RoutingAck.statusStored) {
        if (entry.messageIdHex.startsWith(_mailboxAckPrefix)) {
          final announcement = group.announcement;
          if (announcement != null &&
              entry.messageIdHex == '$_mailboxAckPrefix${announcement.key}') {
            announcement.confirmedBy.add(memberIdHex);
            _completeAnnouncement(group);
          }
        } else if (entry.messageIdHex.startsWith(_rotationAckPrefix) &&
            group.ledger.confirmed(
              entry.messageIdHex.substring(_rotationAckPrefix.length),
              memberIdHex,
            )) {
          _emitGroupState(group);
          RpLog.debug(
            'RedPandaLightClient: rotation box for $memberIdHex confirmed '
            'delivered (${latencyMs}ms)',
          );
        }
      }
      return null;
    }
    // T234: the target mailbox was not found — further paths to it end at its
    // host, and the counterpart may have new ones (lookup throttled inside).
    if (ack.status == RoutingAck.statusHandleExpired &&
        !_groups.containsKey(entry.channelId)) {
      final target = entry.targetOhIdHex;
      if (target != null &&
          counterpartOhIds(
            entry.channelId,
          ).any((id) => _hexEncode(id) == target)) {
        _expiredTargets[target] = _elapsed();
        if (entry.way?.index == 0) entry.way!.attempt.lostMailbox = target;
      }
      // A side copy searches only while no copy is known to be stored.
      if (!entry.isSide || !entry.way!.attempt.stored) {
        unawaited(_recoverViaRendezvous(entry.channelId));
      }
    }
    entry.way?.attempt.result(
      entry.way!.index,
      status: ack.status,
      serverTimeMs: ack.timestampMs,
    );
    final lost = entry.way?.attempt.deadEnd;
    if (lost != null &&
        counterpartOhIds(entry.channelId).any((id) => _hexEncode(id) == lost)) {
      _lostSearch.open(entry.channelId);
    }
    // Of a side copy only "stored" counts for the message.
    if (!entry.isSide || ack.status == RoutingAck.statusStored) {
      _emitState(
        RoutingAckUpdate.ack(
          channelId: entry.channelId,
          messageIdHex: entry.messageIdHex,
          status: ack.status,
          latencyMs: latencyMs,
          memberIdHex: entry.memberIdHex,
        ),
      );
    }
    RpLog.debug(
      'RedPandaLightClient: R-ACK for message ${entry.messageIdHex} '
      '(status ${ack.status}, ${latencyMs}ms)',
    );
    return null;
  }

  /// Sends a Channel-ACK (MS06) for a received message: an empty
  /// ChannelMessage whose ack_message_id references the acknowledged
  /// message, ratchet-encrypted like any other message.
  ///
  /// Only sent when the channel has the partner's OH id (a forward path to
  /// reply over). Without one — a pure reverse-garlic relationship where we
  /// only ever learned a single-use RGB — the ACK is **skipped**: routing it
  /// over the pending RGB would burn the return path the user's real reply
  /// needs, and there is no other destination. The reply the responder does
  /// send is itself the acknowledgement. Skipping also matters for
  /// correctness: encrypting an ACK advances the ratchet, so emitting a
  /// dead-end ACK would renumber the responder's next real message.
  ///
  /// Requests no R-ACK of its own (ACKs stay lightweight; a lost ACK is
  /// repaired by the next one) and never consumes the pending RGB.
  Future<void> _sendChannelAck(String channelId, Uint8List ackedId) async {
    final sessionFuture = _ratchetSessions[channelId];
    if (sessionFuture == null) return;
    final removals = _unregistrations[channelId];

    // Resolve the destination BEFORE encrypting — a channel-ACK with no
    // forward path must not advance the ratchet or deposit into a void.
    final counterpartOhId = _channelCounterpartOhIds[channelId];
    if (counterpartOhId == null ||
        counterpartOhId.length != GarlicHop.nodeIdLength) {
      return;
    }
    final activePeer = _sendablePeers.firstOrNull;
    if (activePeer == null) {
      RpLog.info(
        'RedPandaLightClient: no active peer to send a channel ack over',
      );
      return;
    }

    final random = Random.secure();
    final ackMessage = ChannelMessage(
      messageId: Uint8List.fromList(
        List<int>.generate(16, (_) => random.nextInt(256)),
      ),
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      content: '',
      ackMessageId: ackedId,
    );
    final session = await sessionFuture;
    final payload = await _batches.whenStored(
      channelId,
      () => session.encrypt(ackMessage, channelId),
    );
    if (_unregistrations[channelId] != removals) return;
    _emitRatchetState(channelId, session);

    // T45: the channel ACK travels over garlic like any other deposit — never
    // a direct FlaschenpostPut. In a degenerate net the route falls back to
    // the connected node itself. Lightweight: no R-ACK requested (a lost ACK
    // is repaired by the next one).
    final route = _garlicRoute(
      activePeer,
      ohEndpoint: _channelCounterpartOhEndpoints[channelId],
      endAtHost: _primaryEndsAtHost(channelId),
    );
    if (route == null ||
        payload.length >
            _onion.maxPayload(route.path.length, suite: route.path.suite)) {
      RpLog.info(
        'RedPandaLightClient: dropping channel ack for $channelId — no garlic '
        'route or payload too large',
      );
      return;
    }
    final packet = await _onion.deliver(
      path: route.path,
      ohId: counterpartOhId,
      payload: payload,
    );
    _submit(activePeer, packet);
    // `msg` is the ACKED message: the Channel-ACK's own id is never seen
    // anywhere else.
    _diagSendAttempt(
      kind: 'channel-ack',
      submitVia: activePeer,
      hops: route.path.hops,
      targetOhId: counterpartOhId,
      packet: packet,
      channelId: channelId,
      messageIdHex: _hexEncode(ackedId),
      targetHost: _channelCounterpartOhEndpoints[channelId],
    );
  }

  @override
  Future<String> sendSign(
    String conversationId,
    Sign sign, {
    required bool otherMailbox,
    DateTime? deadline,
  }) => _sendQuiet(
    conversationId,
    deadline: deadline,
    failure: (why, encrypted) => SignSendException(
      conversationId,
      why,
      encrypted: encrypted,
      blocked: _batches.isBlocked(conversationId),
    ),
    // The usual mailbox, or with [otherMailbox] the next known one.
    mailbox: () {
      var ohId = _channelCounterpartOhIds[conversationId];
      var endpoint = _channelCounterpartOhEndpoints[conversationId];
      var atHost = _primaryEndsAtHost(conversationId);
      if (otherMailbox) {
        final usual = ohId == null ? null : _hexEncode(ohId);
        final other = _partnerMailboxes(
          conversationId,
        ).where((t) => _hexEncode(t.ohId) != usual).firstOrNull;
        if (other != null) {
          ohId = other.ohId;
          endpoint = other.endpoint;
          atHost = _endsAtHost(other);
        }
      }
      return (ohId: ohId, endpoint: endpoint, atHost: atHost);
    },
    message: (id, timestampMs) => ChannelMessage(
      messageId: id,
      timestampMs: timestampMs,
      content: '',
      ackMessageId: id,
      sign: sign,
    ),
    // The other side is asked for an answer: fetch at the fast pace.
    answerExpected: sign.ask,
    diagKind: 'sign',
  );

  @override
  Future<void> sendPictureReport(
    String conversationId,
    PictureReport report, {
    required int turn,
    DateTime? deadline,
  }) async {
    PictureReportSendException failed(String why, bool encrypted) =>
        PictureReportSendException(
          conversationId,
          why,
          encrypted: encrypted,
          blocked: _batches.isBlocked(conversationId),
        );
    if (report.fault != null) throw failed('not a report to send', false);
    await _sendQuiet(
      conversationId,
      deadline: deadline,
      failure: failed,
      // One after the other, so that a dead mailbox does not get them all.
      mailbox: () {
        final targets = _partnerMailboxes(conversationId);
        if (targets.isEmpty) return (ohId: null, endpoint: null, atHost: false);
        final target = targets[turn % targets.length];
        return (
          ohId: target.ohId,
          endpoint: target.endpoint,
          atHost: _endsAtHost(target),
        );
      },
      // Its own id as the acknowledged one: an app without pictures takes it
      // for a receipt of nothing, not for an empty message.
      message: (id, timestampMs) => ChannelMessage(
        messageId: id,
        timestampMs: timestampMs,
        content: '',
        ackMessageId: id,
        pictureReport: report,
      ),
      // Pieces may be asked for.
      answerExpected: true,
      diagKind: 'picture-report',
    );
  }

  List<_CounterpartOh> _partnerMailboxes(String channelId) =>
      _channelCounterpartOhSet[channelId]
          ?.where((t) => t.ohId.length == GarlicHop.nodeIdLength)
          .toList(growable: false) ??
      const [];

  /// Sends what is no chat message to one mailbox of the contact: no routing
  /// ACK, no reply path. Returns the message id (hex). Throws what [failure]
  /// makes, which is told whether the ratchet has moved.
  Future<String> _sendQuiet(
    String conversationId, {
    required DateTime? deadline,
    required QuietSendException Function(String why, bool encrypted) failure,
    required ({List<int>? ohId, String? endpoint, bool atHost}) Function()
    mailbox,
    required ChannelMessage Function(Uint8List id, int timestampMs) message,
    required bool answerExpected,
    required String diagKind,
  }) async {
    final latest = deadline ?? _now().add(signDeadline);
    var encrypted = false;
    QuietSendException failed(String why) => failure(why, encrypted);
    try {
      final sessionFuture = _ratchetSessions[conversationId];
      if (sessionFuture == null) throw failed('no keys');
      final removals = _unregistrations[conversationId];
      final activePeer = _sendablePeers.firstOrNull;
      if (activePeer == null) throw failed('no active peer');

      final (:ohId, :endpoint, :atHost) = mailbox();
      if (ohId == null || ohId.length != GarlicHop.nodeIdLength) {
        throw failed('no mailbox');
      }
      // Before encrypting: nothing is encrypted for what cannot leave.
      final route = _garlicRoute(
        activePeer,
        ohEndpoint: endpoint,
        endAtHost: atHost,
      );
      if (route == null) throw failed('no route');

      final id = crypto.random.bytes(Sign.idLength);
      final outgoing = message(id, _now().millisecondsSinceEpoch);
      final session = await sessionFuture;
      final payload = await _batches.whenStored(conversationId, () {
        if (_unregistrations[conversationId] != removals) {
          throw failed('chat removed');
        }
        // A clock set back ends it as well.
        final left = latest.difference(_now());
        if (left.isNegative || left > signDeadline) throw failed('too late');
        encrypted = true;
        return session.encrypt(outgoing, conversationId);
      });
      if (_unregistrations[conversationId] != removals) {
        throw failed('chat removed');
      }
      _emitRatchetState(conversationId, session);
      if (payload.length >
          _onion.maxPayload(route.path.length, suite: route.path.suite)) {
        throw failed('too large for the route');
      }
      final packet = await _onion.deliver(
        path: route.path,
        ohId: ohId,
        payload: payload,
      );
      _submit(activePeer, packet);
      if (answerExpected) _notePollActivity();
      _diagSendAttempt(
        kind: diagKind,
        submitVia: activePeer,
        hops: route.path.hops,
        targetOhId: ohId,
        packet: packet,
        channelId: conversationId,
        targetHost: endpoint,
      );
      return _hexEncode(id);
    } on QuietSendException {
      rethrow;
    } catch (e) {
      throw failed('${e.runtimeType}');
    }
  }

  @override
  Future<void> sendPicturePiece(
    String conversationId,
    Uint8List bytes, {
    required int turn,
  }) async {
    if (_groups.containsKey(conversationId) ||
        PicturePieces.idOf(bytes) == null) {
      throw DepositException(DepositStatus.badRequest);
    }
    if (!_channelEncryptionKeys.containsKey(conversationId)) {
      throw GroupNotRegisteredException(
        conversationId,
        'sendPicturePiece: channel $conversationId has no keys registered',
      );
    }
    if (_batches.isBlocked(conversationId)) {
      throw DepositException('received data of this chat is not stored');
    }
    final removals = _unregistrations[conversationId];
    final targets = _partnerMailboxes(conversationId);
    if (targets.isEmpty) {
      unawaited(_recoverViaRendezvous(conversationId));
      throw UnknownCounterpartException(conversationId);
    }
    final target = targets[turn % targets.length];
    final activePeer = _sendablePeers.firstOrNull;
    final route = activePeer == null
        ? null
        : _garlicRoute(
            activePeer,
            ohEndpoint: target.endpoint,
            endAtHost: _endsAtHost(target),
          );
    if (activePeer == null || route == null) {
      throw DepositException(DepositStatus.noRoute);
    }
    if (bytes.length >
        _onion.maxPayload(route.path.length, suite: route.path.suite)) {
      throw DepositException(DepositStatus.badRequest);
    }
    // A report is likely: fetch at the fast pace.
    _notePollActivity();
    // Nothing is encrypted with the keys of the chat, so it waits for no
    // batch and takes no ratchet step.
    final Uint8List packet;
    try {
      packet = await _onion.deliver(
        path: route.path,
        ohId: target.ohId,
        payload: bytes,
      );
      if (_unregistrations[conversationId] != removals) {
        throw StateError('channel removed');
      }
      _submit(activePeer, packet);
    } catch (e) {
      RpLog.debug('RedPandaLightClient: a picture piece was not sent: $e');
      throw DepositException(DepositStatus.lost);
    }
    _diagSendAttempt(
      kind: 'picture-piece',
      submitVia: activePeer,
      hops: route.path.hops,
      targetOhId: target.ohId,
      packet: packet,
      channelId: conversationId,
      targetHost: target.endpoint,
    );
  }

  // =========================================================================
  // Groups (Frontend MS08)
  // =========================================================================

  /// Registers a group in the network layer. Applied only on the first
  /// registration of a group id — live state is always at least as advanced
  /// as anything persisted (mirrors [addChannelKeys]).
  @override
  void registerGroup(GroupRegistration registration) {
    if (registration.members.length > maxGroupMembers) {
      throw ArgumentError.value(
        registration.members.length,
        'members',
        'groups support at most $maxGroupMembers members (MS08, Decision 2)',
      );
    }
    // A group that never got a key and comes with another identity is a new
    // join and replaces the earlier one.
    final known = _groups[registration.groupId];
    if (known != null &&
        (known.session.hasEpoch ||
            known.myMemberIdHex == registration.myMemberIdHex)) {
      return;
    }

    _groups[registration.groupId] = _GroupState(
      groupId: registration.groupId,
      myMemberIdHex: registration.myMemberIdHex,
      ledger: GroupLedger.open(
        registration,
        nowMs: _now().millisecondsSinceEpoch,
      ),
      pendingItems: [
        for (final item in registration.pendingItems) Uint8List.fromList(item),
      ],
    );
    _startPolling();
    _fetchKeyed(registration.groupId);
  }

  @override
  void unregisterGroup(String groupId) {
    _groups.remove(groupId);
    // Mailboxes under the id of a 1:1 channel are the channel's.
    if (_channelEncryptionKeys.containsKey(groupId)) return;
    _batches.drop(groupId);
    // Also without the group: a join that did not finish may have left a
    // mailbox behind.
    _unregistrations.update(groupId, (n) => n + 1, ifAbsent: () => 1);
    _giveUpMailboxes(groupId);
  }

  @override
  Future<void> removeChannel(String channelId) async {
    _unregistrations.update(channelId, (n) => n + 1, ifAbsent: () => 1);
    _batches.drop(channelId);
    _restoredChannels.remove(channelId);
    _channelEncryptionKeys.remove(channelId);
    for (final target
        in _channelCounterpartOhSet.remove(channelId) ??
            const <_CounterpartOh>[]) {
      _expiredTargets.remove(_hexEncode(target.ohId));
    }
    _channelCounterpartOhIds.remove(channelId);
    _channelCounterpartOhEndpoints.remove(channelId);
    _ratchetSessions.remove(channelId);
    _scannedChannels.remove(channelId);
    _pendingRgbs.remove(channelId);
    _lostSearch.close(channelId);
    _sessionTagStore.removeChannel(channelId);
    _ackTagStore.removeChannel(channelId);
    _recordLookupTags.removeWhere((tag, lookup) {
      if (lookup.channelId != channelId) return false;
      _recordLookupTagCreatedAt.remove(tag);
      return true;
    });
    _rendezvous.forget(channelId);
    _contactLost.remove(channelId);
    _pairingLookupTimers.remove(channelId)?.cancel();
    _pairingLookupAttempts.remove(channelId);
    _pairingSequenceStarted.remove(channelId);
    _yesterdayLookupTimers.remove(channelId)?.cancel();
    _lastLookupExit.remove(channelId);
    _lastYesterdayExit.remove(channelId);
    _lastRecoveryAttempt.remove(channelId);
    _prePublishHolds.remove(channelId);
    _lastRendezvousPublish.remove(channelId);
    _creatorFirstPublish.remove(channelId);
    _creatorFirstPublishUsed.remove(channelId);
    _rendezvousPublishedOnce.remove(channelId);
    _pendingOhUpdates.remove(channelId);
    _ohUpdateSendRequested.remove(channelId);
    _announcedAfterSwitch.remove(channelId);
    _failoversPutOff.remove(channelId);
    _failoverRefusedAt.remove(channelId);
    _endSearch(channelId);
    // Mailboxes under the id of a group are the group's.
    if (!_groups.containsKey(channelId)) _giveUpMailboxes(channelId);
  }

  /// Gives up all own mailboxes of the group or channel [id].
  void _giveUpMailboxes(String id) {
    _channelsWithoutMailbox.remove(id);
    _lastFetchOkAtMs.remove(id);
    _inactiveOHs.removeWhere((oh) => oh.channelId == id);
    for (final oh in List.of(_registeredOHs)) {
      if (oh.channelId != id) continue;
      _registeredOHs.remove(oh);
      _givenUp[oh] = true;
      final key = _hexEncode(oh.ohId);
      _fetchFailureCounts.remove(key);
      _refusalCounts.remove(key);
      _renewalRefusalCounts.remove(key);
      _reregisteredAt.remove(key);
      _earlierRefusals.remove(key);
      _expiredAtRestore.remove(key);
      _silentSince.remove(key);
      _refusedSince.remove(key);
      _cycleFetchPhase.remove(key);
      _missedNotifyAt.remove(key);
      _pollFollowUpOhs.remove(key);
    }
  }

  /// Publishes the full mutable state of [group] so the app layer can
  /// persist it (on-device only — the crypto state is key material).
  void _emitGroupState(_GroupState group) {
    // Nothing about a group that was left is stored again.
    if (_isGone(group)) return;
    final ledger = group.ledger..revision += 1;
    _emitState(
      GroupStateUpdate(
        groupId: group.groupId,
        myMemberIdHex: group.myMemberIdHex,
        label: group.label,
        keyEpoch: group.session.epoch,
        members: List.unmodifiable(group.members),
        cryptoStateJson: ledger.toJson(),
        pendingItems: [for (final item in group.pendingItems) item.toList()],
        pendingRotations: {
          for (final entry in ledger.pendingRotations.entries)
            entry.key: entry.value.toList(),
        },
        isAdmin: ledger.isAdmin,
        isOut: ledger.isOut,
        leaving: ledger.leaving,
        hasQueued: ledger.intents.queued.isNotEmpty,
        lines: ledger.changes(),
        lostIds: ledger.lostIds(),
        leftDone: ledger.leftDone,
        behind: ledger.behind,
        revision: ledger.revision,
      ),
    );
  }

  Future<String> _sendToGroup(
    _GroupState group,
    MessageBody body, {
    String? messageId,
    int? sentAtMs,
    Set<String>? onlyMemberIds,
  }) async {
    final groupId = group.groupId;
    if (!group.session.hasEpoch) {
      throw StateError(
        'sendMessage: group $groupId has no key epoch yet '
        '(waiting for the first rotation)',
      );
    }

    if (group.ledger.isOut) {
      throw StateError('sendMessage: not a member of group $groupId');
    }

    final Uint8List messageIdBytes;
    if (messageId != null && messageId.isNotEmpty) {
      messageIdBytes = Uint8List.fromList(_hexDecode(messageId));
    } else {
      messageIdBytes = crypto.random.bytes(16);
    }
    final messageIdHex = _hexEncode(messageIdBytes);

    // One ciphertext for every recipient (Decision 1: crypto O(1)). A retry
    // re-encrypts with the next chain key — receivers that already got the
    // message deduplicate on the inner message_id, late ones use the
    // skipped-key store.
    final channelMessage = ChannelMessage(
      messageId: messageIdBytes,
      timestampMs: sentAtMs ?? DateTime.now().millisecondsSinceEpoch,
      content: body.text,
      replyTo: _replyId(body),
      reaction: body.reaction,
    );
    if (_sendablePeers.isEmpty) {
      throw StateError('sendMessage: no active peer available');
    }
    final payload = await _batches.whenStored(
      group.groupId,
      () => group.ledger.encrypt(channelMessage.encode()),
    );
    // Persist immediately: the sending chain has advanced even if the
    // fan-out below fails partially or completely.
    _emitGroupState(group);

    try {
      await _fanOutToGroup(
        group,
        payload,
        messageIdHex: messageIdHex,
        onlyMemberIds: onlyMemberIds,
      );
    } on GroupSendException catch (e) {
      // Attach the used message id: the retry MUST reuse it, otherwise the
      // members already reached would see the re-send as a new message.
      throw GroupSendException(e.failedMemberIds, e.message, messageIdHex);
    }
    return messageIdHex;
  }

  /// Delivers [payload] to every other member's group OH (Decision 7:
  /// forward garlic per recipient; with [messageIdHex] an R-ACK is
  /// requested per delivery). Throws [GroupSendException] listing the
  /// members that could not be reached, or [DepositException] (badRequest)
  /// when the payload is too large for every one of them.
  Future<void> _fanOutToGroup(
    _GroupState group,
    Uint8List payload, {
    String? messageIdHex,
    Set<String>? onlyMemberIds,
  }) async {
    final activePeer = _sendablePeers.firstOrNull;
    if (activePeer == null) {
      throw StateError('group fan-out: no active peer available');
    }

    final failed = <String>[];
    var sent = 0;
    var tooLargeCount = 0;
    DepositException? tooLarge;
    for (final member in group.members) {
      if (member.memberIdHex == group.myMemberIdHex) continue;
      if (onlyMemberIds?.contains(member.memberIdHex) == false) continue;
      try {
        await _sendToGroupMember(
          group,
          member,
          payload,
          activePeer,
          messageIdHex: messageIdHex,
        );
        sent++;
      } catch (e) {
        RpLog.info(
          'RedPandaLightClient: group send to member '
          '${member.memberIdHex} failed: $e',
        );
        if (e is DepositException && e.isBadRequest) {
          tooLarge = e;
          tooLargeCount++;
        }
        failed.add(member.memberIdHex);
      }
    }
    if (sent == 0 && tooLarge != null && tooLargeCount == failed.length) {
      throw tooLarge;
    }
    if (failed.isNotEmpty) {
      throw GroupSendException(failed);
    }
  }

  /// Sends [payload] to one member's group OH over garlic, on the same route
  /// as a direct chat ([_garlicRoute]), with an optional R-ACK request
  /// correlated to the member. Throws [DepositException] when no route can
  /// be built or the payload exceeds the garlic budget.
  /// Returns true when the delivery requested an R-ACK.
  Future<bool> _sendToGroupMember(
    _GroupState group,
    GroupMemberInfo member,
    Uint8List payload,
    ActivePeer submitVia, {
    String? messageIdHex,
    bool isRotation = false,
  }) async {
    final ohId = member.ohId;
    if (ohId == null || ohId.length != GarlicHop.nodeIdLength) {
      throw StateError('member ${member.memberIdHex} has no group OH yet');
    }

    // T234: the member list carries no auth key, so every path to a member
    // ends at the mailbox host while we are connected to it.
    final route = _garlicRoute(
      submitVia,
      ohEndpoint: member.ohEndpoint,
      endAtHost: true,
    );
    if (route == null) {
      throw DepositException('no garlic route to member ${member.memberIdHex}');
    }
    final path = route.path;
    if (payload.length > _onion.maxPayload(path.length, suite: path.suite)) {
      // Re-sending the same content can never succeed (fixed 2048 bytes).
      throw DepositException(DepositStatus.badRequest);
    }
    final returnPath = messageIdHex != null
        ? _buildReturnPath(
            group.groupId,
            submitVia,
            messageIdHex: messageIdHex,
            forward: path,
            targetHost: member.ohEndpoint,
            payloadLength: payload.length,
            tagged: false,
            memberIdHex: member.memberIdHex,
            isRotation: isRotation,
          )
        : null;
    await _deliverAndSubmit(
      submitVia,
      path: path,
      ohId: ohId,
      payload: payload,
      returnPath: returnPath,
      beforeSubmit: () {
        if (_isGone(group)) {
          throw StateError('group ${group.groupId} was left');
        }
      },
    );
    return returnPath != null;
  }

  @override
  Future<void> rotateGroupKey(
    String groupId, {
    required List<GroupMemberInfo> members,
    String? label,

    /// False: seal, install and emit, but send nothing (see
    /// [rotateGroupKeyDeferred]).
    bool deliver = true,
  }) async {
    final group = _groups[groupId];
    if (group == null) {
      throw GroupNotRegisteredException(
        groupId,
        'rotateGroupKey: group $groupId is not registered',
      );
    }
    await group.ledger.change(
      members,
      label ?? group.label,
      budgets: _groupBudgets,
      nowMs: _now().millisecondsSinceEpoch,
      sealedForTesting: rotationSealedForTesting,
    );
    _emitGroupState(group);
    await _drainGroupBuffer(group);

    if (deliver) await _deliverBoxes(group);
  }

  /// Runs between sealing the boxes of a rotation and installing its epoch.
  @visibleForTesting
  Future<void> Function()? rotationSealedForTesting;

  /// The budgets [_buildReturnPath] applies, without the closing host.
  GroupBudgets _groupBudgets() => groupBudgets(_onion);

  /// The largest boxes of a group change under [onion].
  static GroupBudgets groupBudgets(OnionBudgets onion) => (
    plain: onion.maxPayload(defaultHopCount),
    acked: onion.maxAckedPayload(
      defaultHopCount,
      tagged: false,
      returnHopCount: defaultHopCount,
    ),
  );

  @override
  Future<void> rotateGroupKeyDeferred(
    String groupId, {
    required List<GroupMemberInfo> members,
    String? label,
  }) => rotateGroupKey(groupId, members: members, label: label, deliver: false);

  @override
  Future<GroupChangeResult> changeGroup(
    String groupId,
    GroupIntent intent,
  ) async {
    final group = _groups[groupId];
    if (group == null) {
      throw GroupNotRegisteredException(
        groupId,
        'changeGroup: group $groupId is not registered',
      );
    }
    if (!group.ledger.isAdmin) return GroupChangeResult.notAdmin;
    final request = group.ledger.request(intent);
    group.requests++;
    group.awaited.add(request);
    try {
      _emitGroupState(group);
      // Another admin may have been first.
      if (group.ledger.severalAdmins) {
        final inbox = _registeredOHs
            .where((oh) => oh.channelId == groupId && _isGroupInbox(group, oh))
            .toList();
        for (final oh in inbox) {
          _handOn(await fetchMessages(oh));
        }
      }
      await _workGroupIntents(group);
      return group.outcomes[request] ?? GroupChangeResult.queued;
    } finally {
      group.awaited.remove(request);
      group.outcomes.remove(request);
    }
  }

  /// Whether the others deposit into [oh]: the mailbox the own entry names,
  /// or any while none of them is that one.
  bool _isGroupInbox(_GroupState group, OHRegistration oh) {
    final named = group.members
        .where((m) => m.memberIdHex == group.myMemberIdHex)
        .firstOrNull
        ?.ohId;
    return named == null ||
        _sameBytes(oh.ohId, named) ||
        !_registeredOHs.any(
          (o) => o.channelId == group.groupId && _sameBytes(o.ohId, named),
        );
  }

  /// Makes the queued changes, one call at a time. With several admins only
  /// after a fetch begun since the last one was asked for.
  Future<void> _workGroupIntents(_GroupState group) async {
    final ledger = group.ledger;
    if (_isGone(group) || ledger.intents.queued.isEmpty) return;
    if (ledger.severalAdmins && group.fetched < group.requests) return;
    final results = await ledger.workIntents(
      budgets: _groupBudgets,
      nowMs: _now().millisecondsSinceEpoch,
    );
    for (final (_, outcome, request) in results) {
      // Only what a call still waits for.
      if (!group.awaited.contains(request)) continue;
      group.outcomes[request] = switch (outcome) {
        GroupIntentOutcome.made => GroupChangeResult.done,
        GroupIntentOutcome.nothingToDo => GroupChangeResult.nothingToDo,
        GroupIntentOutcome.lastAdmin => GroupChangeResult.lastAdmin,
        GroupIntentOutcome.tooLarge => GroupChangeResult.tooLarge,
      };
    }
    if (results.isEmpty) return;
    _emitGroupState(group);
    // The list may name who wrote what is held.
    await _drainGroupBuffer(group);
  }

  /// The part of a sweep which needs no call of the app: ageing, queued
  /// changes, and boxes whose state is known to be stored.
  Future<void> _tendGroup(_GroupState group) async {
    if (_isGone(group)) return;
    await group.ledger.settle(nowMs: _now().millisecondsSinceEpoch);
    // What was restored is tried once, to learn what it is held under.
    if (!group.bufferTried) {
      group.bufferTried = true;
      await _drainGroupBuffer(group);
    }
    if (_dropOrphanedItems(group)) _emitGroupState(group);
    await _workGroupIntents(group);
    await _deliverBoxes(group, automatic: true);
  }

  @override
  Future<void> retryPendingRotations(
    String groupId, {
    int? storedEpoch,
    int? storedRevision,
  }) async {
    final group = _groups[groupId];
    if (group == null) {
      throw GroupNotRegisteredException(
        groupId,
        'retryPendingRotations: group $groupId is not registered',
      );
    }
    if (storedRevision != null && storedRevision > group.storedRevision) {
      group.storedRevision = storedRevision;
    }
    await _workGroupIntents(group);
    // The app has not stored this epoch yet. Sending now could hand out a
    // secret that a restart forgets; a later call delivers. A lower epoch
    // may mean the app lost the update, so it gets the state again.
    final byEpoch = (storedRevision ?? 0) == 0 && storedEpoch != null;
    final stale = byEpoch && storedEpoch != group.session.epoch;
    if (stale) {
      if (storedEpoch < group.session.epoch) _emitGroupState(group);
      return;
    }
    if (group.ledger.pendingRotations.values.any(
      (box) => isOversizeRotationBox(box, _onion),
    )) {
      // T236: such a box cannot be sent, so rotate anew. In a group too large
      // for that the boxes stay stored as the mark of it.
      if (group.tooLargeToRotate) return;
      try {
        // With a stored state the new one is not stored yet: send it with
        // the next call.
        await rotateGroupKey(
          groupId,
          members: group.members,
          deliver: storedEpoch == null && storedRevision == null,
        );
      } on GroupTooLargeException {
        group.tooLargeToRotate = true;
        RpLog.info(
          'RedPandaLightClient: group $groupId is too large for a key '
          'rotation, its boxes stay pending',
        );
      }
      return;
    }
    await _deliverBoxes(
      group,
      storedEpoch: storedEpoch,
      storedRevision: storedRevision,
    );
  }

  /// Delivers the sealed boxes of [group] with an R-ACK request per box: a box
  /// stays until its R-ACK confirms the deposit (Decision 10 — a member
  /// without its rotation is stuck buffering, so submission alone must not
  /// count as delivered). An own box submitted without an R-ACK request is
  /// dropped after a few submissions; a notice or a change passed on after
  /// some in any case, with growing pauses. [automatic]: nobody said what is
  /// stored. Throws [GroupSendException] when own boxes could not even be
  /// submitted.
  Future<void> _deliverBoxes(
    _GroupState group, {
    int? storedEpoch,
    int? storedRevision,
    bool automatic = false,
  }) async {
    final ledger = group.ledger;
    final now = _now();
    final boxes = [
      for (final b in ledger.sendable(
        storedEpoch: storedEpoch,
        storedRevision: storedRevision,
      ))
        if ((!automatic ||
                !b.own ||
                b.limited && b.revision <= group.storedRevision) &&
            !(group.nextTry[(b.recordId, b.memberIdHex)]?.isAfter(now) ??
                false))
          b,
    ];
    if (boxes.isEmpty) return;
    final own = [
      for (final b in boxes)
        if (!b.limited) b.memberIdHex,
    ];
    final activePeer = _sendablePeers.firstOrNull;
    if (activePeer == null) {
      if (own.isEmpty) return;
      throw GroupSendException(
        own,
        'no active peer to deliver rotation boxes over',
      );
    }

    final failed = <String>[];
    var changed = false;
    for (final box in boxes) {
      try {
        final acked = await _sendToGroupMember(
          group,
          box.recipient,
          box.box,
          activePeer,
          messageIdHex: '$_rotationAckPrefix${box.recordId}',
          isRotation: true,
        );
        if (box.limited) {
          group.nextTry[(box.recordId, box.memberIdHex)] = now.add(
            Duration(minutes: min(1 << box.attempts, 30)),
          );
        }
        if (ledger.attempted(box.recordId, box.memberIdHex, acked: acked)) {
          changed = true;
        }
      } catch (e) {
        RpLog.info(
          'RedPandaLightClient: rotation box for ${box.memberIdHex} '
          'not delivered: $e',
        );
        if (!box.limited) failed.add(box.memberIdHex);
      }
    }
    if (changed) _emitGroupState(group);
    if (failed.isNotEmpty) {
      throw GroupSendException(
        failed,
        'rotation boxes still pending for ${failed.length} member(s)',
      );
    }
  }

  @override
  Future<void> sendPairing(
    String channelId, {
    List<int>? commit,
    List<int>? nonce,
  }) async {
    final pairing = PairingMessage.of(commit, nonce);
    if (pairing == null) {
      throw ArgumentError('sendPairing: one of commit and nonce, 32 bytes');
    }
    final removals = _unregistrations[channelId];
    // Everything is checked first: a send that cannot go out takes no
    // ratchet step.
    final sessionFuture = _ratchetSessions[channelId];
    if (sessionFuture == null) {
      throw PairingSendException(channelId, 'no keys registered');
    }
    final activePeer = _sendablePeers.firstOrNull;
    if (activePeer == null) {
      throw PairingSendException(channelId, 'no active peer available');
    }
    final targets =
        _channelCounterpartOhSet[channelId]
            ?.where((t) => t.ohId.length == GarlicHop.nodeIdLength)
            .toList(growable: false) ??
        const <_CounterpartOh>[];
    if (targets.isEmpty) {
      throw PairingSendException(channelId, 'no counterpart mailbox');
    }
    if (targets.every(
      (t) =>
          _garlicRoute(
            activePeer,
            ohEndpoint: t.endpoint,
            endAtHost: _endsAtHost(t),
          ) ==
          null,
    )) {
      throw PairingSendException(channelId, 'no garlic route');
    }
    // the answer is expected soon
    _notePollActivity();
    final messageId = crypto.random.bytes(16);
    final session = await sessionFuture;
    final message = ChannelMessage(
      messageId: messageId,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      content: '',
      pairingCommit: pairing.commit,
      pairingNonce: pairing.nonce,
      // Only the scanner's number carries it; with it still far below a cell.
      senderName: pairing.nonce != null && _scannedChannels.contains(channelId)
          ? await _nameToAttach(channelId, session)
          : null,
    );
    final payload = await _batches.whenStored(
      channelId,
      () => session.encrypt(message, channelId),
    );
    if (_unregistrations[channelId] != removals) {
      throw PairingSendException(channelId, 'removed', encrypted: true);
    }
    _emitRatchetState(channelId, session);
    try {
      await _depositViaGarlicToAll(activePeer, targets, payload, channelId);
    } catch (e) {
      throw PairingSendException(channelId, '$e', encrypted: true);
    }
  }

  /// Sends a group handshake over the existing 1:1 channel [channelId]
  /// (Decision 8), ratchet-encrypted like any other 1:1 message.
  @override
  Future<void> sendGroupHandshake(String channelId, List<int> handshake) async {
    final removals = _unregistrations[channelId];
    final sessionFuture = _ratchetSessions[channelId];
    if (sessionFuture == null) {
      throw StateError(
        'sendGroupHandshake: channel $channelId has no keys registered',
      );
    }
    final counterpartOhId = _channelCounterpartOhIds[channelId];
    if (counterpartOhId == null ||
        counterpartOhId.length != GarlicHop.nodeIdLength) {
      throw StateError(
        'sendGroupHandshake: channel $channelId has no counterpart OH',
      );
    }
    final activePeer = _sendablePeers.firstOrNull;
    if (activePeer == null) {
      throw StateError('sendGroupHandshake: no active peer available');
    }

    final message = ChannelMessage(
      messageId: crypto.random.bytes(16),
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      content: '',
      groupHandshake: Uint8List.fromList(handshake),
    );
    final session = await sessionFuture;

    // Route and size are checked first: a send that cannot go out takes no
    // ratchet step.
    final route = _garlicRoute(
      activePeer,
      ohEndpoint: _channelCounterpartOhEndpoints[channelId],
      endAtHost: _primaryEndsAtHost(channelId),
    );
    if (route == null) {
      throw DepositException('no garlic route for channel $channelId');
    }
    final length = MessageCryptoV4.minPayloadLength + message.encode().length;
    if (length >
        _onion.maxPayload(route.path.length, suite: route.path.suite)) {
      throw DepositException(DepositStatus.badRequest);
    }
    final payload = await _batches.whenStored(
      channelId,
      () => session.encrypt(message, channelId),
    );
    if (_unregistrations[channelId] != removals) {
      throw StateError('sendGroupHandshake: channel $channelId was removed');
    }
    _emitRatchetState(channelId, session);
    final packet = await _onion.deliver(
      path: route.path,
      ohId: counterpartOhId,
      payload: payload,
    );
    _submit(activePeer, packet);
  }

  /// Broadcasts a rename to the group (admin only): a GroupControl info
  /// update inside a regular v5 group message.
  @override
  Future<void> sendGroupInfoUpdate(String groupId, String label) async {
    final group = _groups[groupId];
    if (group == null) {
      throw GroupNotRegisteredException(
        groupId,
        'sendGroupInfoUpdate: group $groupId is not registered',
      );
    }
    if (!group.ledger.isAdmin) {
      throw StateError('only the group admin can rename the group');
    }
    // With several admins a rename is a change like any other.
    if (group.ledger.severalAdmins) {
      await changeGroup(groupId, GroupIntent.rename(label));
      return;
    }
    if (!group.session.hasEpoch) {
      throw StateError('group $groupId has no key epoch yet');
    }

    final messageId = crypto.random.bytes(16);
    group.ledger.applyRename(
      group.myMemberIdHex,
      label,
      messageId: _hexEncode(messageId),
    );
    group.tooLargeToRotate = false; // a shorter name may make it fit
    final control = GroupControl.info(GroupInfoUpdate(name: label)).encode();
    final message = ChannelMessage(
      messageId: messageId,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      content: '',
      groupControl: control,
    );
    final payload = await _batches.whenStored(
      group.groupId,
      () => group.ledger.encrypt(message.encode()),
    );
    _emitGroupState(group);
    await _fanOutToGroup(group, payload);
  }

  /// Handles one mail item fetched from a group OH: v5 group messages
  /// (chat, channel-ACKs, control broadcasts) and v6 sealed controls
  /// (rotations). Unknown-epoch items are buffered (Decision 10) — the
  /// fetch acknowledgement deletes them server-side, so dropping would
  /// lose them.
  Future<void> _handleGroupItem(
    _GroupState group,
    MailItem item,
    List<DecryptedMessage> messages,
    List<Uint8List> ackedMessageIds,
  ) async {
    final payload = item.payload;
    if (payload.isEmpty) return;

    if (payload[0] == GroupCryptoSession.versionSealedControl) {
      await _handleSealedGroupControl(group, payload);
      return;
    }
    if (payload[0] != GroupCryptoSession.versionGroupMessage) {
      RpLog.info(
        'RedPandaLightClient: dropping group mail item with unknown '
        'version ${payload[0]}',
      );
      return;
    }

    try {
      final result = await group.ledger.decrypt(payload);
      final ChannelMessage channelMessage;
      try {
        channelMessage = ChannelMessage.decode(result.plaintext);
      } on FormatException {
        // `decrypt` has advanced the sender chain (or dropped a used skipped
        // key) once signature and tag verified; persist that before the
        // item is dropped below. It throws before any change otherwise.
        _emitGroupState(group);
        rethrow;
      }
      _noteSender(group, result, channelMessage);

      // Signs and pictures are between two contacts only.
      if (channelMessage.isSign || channelMessage.isPictureReport) {
        _emitGroupState(group);
        return;
      }
      if (channelMessage.isChannelAck) {
        _emitState(
          ChannelAckUpdate(
            channelId: group.groupId,
            messageIdHex: _hexEncode(channelMessage.ackMessageId!),
            memberIdHex: result.senderMemberIdHex,
          ),
        );
        _emitGroupState(group);
        return;
      }
      if (channelMessage.isGroupControl) {
        _applyGroupControlMessage(group, result, channelMessage);
        _emitGroupState(group);
        return;
      }

      messages.add(
        _incoming(
          channelMessage,
          channelId: group.groupId,
          senderMemberIdHex: result.senderMemberIdHex,
        ),
      );
      ackedMessageIds.add(Uint8List.fromList(channelMessage.messageId));
      _emitGroupState(group);
    } on GroupUnknownEpochException catch (e) {
      if (group.pendingItems.length < maxPendingGroupItems) {
        final held = Uint8List.fromList(payload);
        group.pendingItems.add(held);
        if (e.heldUnder case final id?) group.heldUnder[held] = id;
        _emitGroupState(group);
        RpLog.info(
          'RedPandaLightClient: buffering group item for unknown '
          'epoch ${e.epoch} (${group.pendingItems.length} buffered)',
        );
      } else {
        RpLog.info(
          'RedPandaLightClient: pending-item buffer full, dropping group '
          'item for epoch ${e.epoch}',
        );
      }
    } on GroupCryptoException catch (e) {
      RpLog.info('RedPandaLightClient: dropping group item: $e');
    } on AeadAuthenticationException catch (e) {
      RpLog.info('RedPandaLightClient: dropping group item: $e');
    } on FormatException catch (e) {
      RpLog.info('RedPandaLightClient: dropping malformed group item: $e');
    }
  }

  void _noteSender(
    _GroupState group,
    GroupDecryptResult result,
    ChannelMessage message,
  ) => group.ledger.noteSender(
    result,
    sentAtMs: message.timestampMs,
    nowMs: _now().millisecondsSinceEpoch,
  );

  /// Applies a GroupControl that arrived as a regular group message
  /// (currently only the rename); mutations are only accepted from the
  /// pinned admin (Decision 9).
  void _applyGroupControlMessage(
    _GroupState group,
    GroupDecryptResult envelope,
    ChannelMessage message,
  ) {
    final senderMemberIdHex = envelope.senderMemberIdHex;
    final GroupControl control;
    try {
      control = GroupControl.decode(message.groupControl!);
    } on FormatException catch (e) {
      RpLog.info('RedPandaLightClient: dropping malformed group control: $e');
      return;
    }
    final mailbox = control.mailboxUpdate;
    if (mailbox != null) {
      if (!ignoresGroupMailboxesForTesting) {
        _applyMemberMailbox(group, envelope, mailbox);
      }
      return;
    }
    final info = control.infoUpdate;
    if (info == null) {
      // Rotations never travel as group messages (they need the new epoch
      // to be readable before it is installed) — sealed v6 only.
      RpLog.info(
        'RedPandaLightClient: ignoring non-info group control in a v5 message',
      );
      return;
    }
    final renamed = group.ledger.applyRename(
      senderMemberIdHex,
      info.name,
      messageId: _hexEncode(message.messageId),
    );
    if (!renamed) {
      RpLog.info(
        'RedPandaLightClient: rejecting group rename from '
        '$senderMemberIdHex',
      );
    }
  }

  /// Replaces the mailbox of the authenticated sender of [update], and of
  /// nobody else, and answers a changed one.
  void _applyMemberMailbox(
    _GroupState group,
    GroupDecryptResult envelope,
    MemberMailboxUpdate update,
  ) {
    final sender = envelope.senderMemberIdHex;
    final index = group.members.indexWhere((m) => m.memberIdHex == sender);
    if (index < 0 || sender == group.myMemberIdHex) {
      RpLog.info(
        'RedPandaLightClient: dropping the mailbox update of a non-member '
        '$sender',
      );
      return;
    }
    if (!group.ledger.applyMailbox(envelope, update.ohId, update.ohEndpoint)) {
      return;
    }
    unawaited(
      _replyGroupMailbox(group, sender).catchError((Object e) {
        RpLog.info(
          'RedPandaLightClient: mailbox update for member $sender not '
          'sent: $e',
        );
      }),
    );
  }

  /// A sealed control (envelope v6): the ledger checks and applies it; then
  /// the pending-item buffer is drained (Decision 10).
  Future<void> _handleSealedGroupControl(
    _GroupState group,
    List<int> payload,
  ) async {
    final result = await group.ledger.receive(
      payload,
      nowMs: _now().millisecondsSinceEpoch,
    );
    if (result != GroupReceipt.applied) return;
    RpLog.info(
      'RedPandaLightClient: group ${group.groupId} is at epoch '
      '${group.session.epoch} (${group.members.length} members)',
    );
    _emitGroupState(group);
    await _drainGroupBuffer(group);
    // What is passed on to the others.
    unawaited(
      _deliverBoxes(group, automatic: true).catchError((Object e) {
        RpLog.info('RedPandaLightClient: group boxes not sent: $e');
      }),
    );
  }

  /// Forgets the items held under a record whose keys are gone: nothing opens
  /// them any more. True if there was one.
  bool _dropOrphanedItems(_GroupState group) {
    final before = group.pendingItems.length;
    group.pendingItems.removeWhere((item) {
      final id = group.heldUnder[item];
      return id != null && !group.session.holds(id);
    });
    group.heldUnder.removeWhere(
      (item, _) => !group.pendingItems.contains(item),
    );
    return group.pendingItems.length != before;
  }

  /// Retries the buffered unknown-epoch items after a rotation installed
  /// new keys (Decision 10). Still-unknown epochs go back into the buffer.
  Future<void> _drainGroupBuffer(_GroupState group) async {
    if (group.pendingItems.isEmpty) return;
    // Not waited for: the caller may be inside a fetch.
    final hold = _batches.hold(group.groupId);
    if (hold is Blocked) return;
    final batch = hold is OpenBatch ? hold : null;
    final before = group.pendingItems.length;
    final ackedMessageIds = <Uint8List>[];
    var opened = false;

    // Each stays in the buffer until it is dealt with, as a state may be
    // stored meanwhile.
    for (final payload in List.of(group.pendingItems)) {
      if (!group.pendingItems.contains(payload)) continue;
      try {
        final result = await group.ledger.decrypt(payload);
        opened = true;
        group.pendingItems.remove(payload);
        final channelMessage = ChannelMessage.decode(result.plaintext);
        _noteSender(group, result, channelMessage);
        if (channelMessage.isSign || channelMessage.isPictureReport) continue;
        if (channelMessage.isChannelAck) {
          _emitState(
            ChannelAckUpdate(
              channelId: group.groupId,
              messageIdHex: _hexEncode(channelMessage.ackMessageId!),
              memberIdHex: result.senderMemberIdHex,
            ),
          );
          continue;
        }
        if (channelMessage.isGroupControl) {
          _applyGroupControlMessage(group, result, channelMessage);
          continue;
        }
        if (!_isGone(group)) {
          _emitState(
            _incoming(
              channelMessage,
              channelId: group.groupId,
              senderMemberIdHex: result.senderMemberIdHex,
            ),
          );
        }
        ackedMessageIds.add(Uint8List.fromList(channelMessage.messageId));
      } on GroupUnknownEpochException catch (e) {
        if (e.heldUnder case final id?) group.heldUnder[payload] = id;
      } catch (e) {
        group.pendingItems.remove(payload);
        RpLog.info(
          'RedPandaLightClient: dropping buffered group item on drain: $e',
        );
      }
    }
    _dropOrphanedItems(group);
    if (opened || group.pendingItems.length != before) _emitGroupState(group);

    void confirm(Set<String> notStored) {
      for (final ackedId in ackedMessageIds) {
        if (notStored.contains(_hexEncode(ackedId))) continue;
        unawaited(
          _sendGroupAck(group, ackedId).catchError((Object e) {
            RpLog.info('RedPandaLightClient: failed to send group ack: $e');
          }),
        );
      }
    }

    if (batch == null) return confirm(const {});
    batch.onStored(confirm);
    _batches.release(batch);
  }

  /// Confirms receipt of a group message to all members (Decision 13):
  /// a regular v5 message carrying only ack_message_id, fire-and-forget
  /// and without an own R-ACK request (acks stay lightweight, as in 1:1).
  Future<void> _sendGroupAck(_GroupState group, Uint8List ackedId) async {
    if (!group.session.hasEpoch || group.ledger.isOut || _isGone(group)) return;
    final ackMessage = ChannelMessage(
      messageId: crypto.random.bytes(16),
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      content: '',
      ackMessageId: ackedId,
    );
    final payload = await _batches.whenStored(
      group.groupId,
      () => group.ledger.encrypt(ackMessage.encode()),
    );
    _emitGroupState(group);
    try {
      await _fanOutToGroup(group, payload);
    } on GroupSendException catch (e) {
      // A lost ack only leaves the sender's message at `routed`.
      RpLog.info('RedPandaLightClient: group ack fan-out incomplete: $e');
    }
  }

  /// Decodes and surfaces a group handshake fetched from a 1:1 channel.
  void _emitGroupHandshake(String channelId, Uint8List handshakeBytes) {
    final GroupHandshake handshake;
    try {
      handshake = GroupHandshake.decode(handshakeBytes);
    } on FormatException catch (e) {
      RpLog.info('RedPandaLightClient: dropping malformed group handshake: $e');
      return;
    }
    if (handshake.isProposal) {
      _emitState(
        GroupHandshakeEvent(
          channelId: channelId,
          isProposal: true,
          groupIdHex: handshake.proposalGroupIdHex!,
          groupName: handshake.proposalGroupName,
          adminMemberIdHex: handshake.proposalAdminMemberIdHex,
        ),
      );
    } else if (!usableX25519Pub(handshake.acceptX25519PubHex!)) {
      RpLog.info('RedPandaLightClient: dropping a join with an unusable key');
    } else {
      _emitState(
        GroupHandshakeEvent(
          channelId: channelId,
          isProposal: false,
          groupIdHex: handshake.acceptGroupIdHex!,
          memberIdHex: handshake.acceptMemberIdHex,
          x25519PubHex: handshake.acceptX25519PubHex,
          ohId: handshake.acceptOhId,
          ohEndpoint: handshake.acceptOhEndpoint,
        ),
      );
    }
  }

  /// Reads the answer of [peer]. One that cannot be read is null on protocol
  /// 24; on protocol 23 the error reaches the caller.
  T? _readAnswer<T>(
    ActivePeer peer,
    T Function(List<int> bytes) parse,
    List<int> bytes,
  ) {
    try {
      return parse(bytes);
    } catch (e) {
      if (!peer.protocol24) rethrow;
      RpLog.info('RedPandaLightClient: dropping an unreadable answer: $e');
      return null;
    }
  }

  /// Sends an AckFetchRequest for [oh] confirming receipt of all mail items
  /// up to and including [ackedSequenceId]; the Full Node deletes them.
  /// Returns true if the node confirmed the acknowledgement.
  Future<bool> ackFetch(OHRegistration oh, int ackedSequenceId) async {
    final activePeer = _mailboxPeer(oh, 'ackFetch()');
    if (activePeer == null) {
      RpLog.info('RedPandaLightClient: ackFetch() no active peer available');
      return false;
    }

    final random = Random.secure();
    final nonce = Uint8List.fromList(
      List<int>.generate(16, (_) => random.nextInt(256)),
    );
    final host = activePeer.identity;
    final request = await _mailboxRequests.ack(
      oh,
      ackedSequenceId,
      DateTime.now(),
      nonce,
      host: host,
    );
    if (!_stillSendable(activePeer, host)) return false;

    // Register for command 157 (OUTBOUND_ACK_FETCH_RES) before sending
    final responses = _responsesOf(activePeer).acks;
    final completer = responses.register();

    activePeer.sendCommand(
      _cmdOutboundAckFetchReq,
      Uint8List.fromList(request.writeToBuffer()),
    );

    final List<int> responseBytes;
    try {
      responseBytes = await completer.future.timeout(ohResponseTimeout);
    } on TimeoutException {
      responses.abandon(completer);
      RpLog.info(
        'RedPandaLightClient: ackFetch() timed out waiting for response',
      );
      return false;
    }

    final response = _readAnswer(
      activePeer,
      AckFetchResponse.fromBuffer,
      responseBytes,
    );
    if (response == null) return false;
    if (response.status != Status.OK) {
      RpLog.info(
        'RedPandaLightClient: ackFetch() non-OK status: ${response.status}',
      );
      return false;
    }
    return true;
  }

  static String _hexEncode(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  /// Decodes a hex string into bytes.
  static List<int> _hexDecode(String hex) {
    if (hex.length.isOdd) {
      throw FormatException('odd-length hex string: ${hex.length}');
    }
    final out = List<int>.filled(hex.length ~/ 2, 0);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  void _startPolling() {
    if (_disconnected) return;
    if (!_pollingEnabled) {
      _pollingEnabled = true;
      // Already connected when the first handle appears (e.g. restore on
      // app start finishing after the connection is up): check the mailbox
      // right away instead of waiting a full idle interval. Not yet
      // connected: the connect edge in _updateStatus pulls the first poll
      // forward once the connection is up.
      final connected = _sendablePeers.isNotEmpty;
      _schedulePoll(connected ? const Duration(seconds: 2) : _pollInterval);
    }
    _renewalTimer ??= Timer.periodic(renewalCheckInterval, (_) {
      checkAndRenewExpiringHandles();
      _republishDueRendezvousRecords();
    });
  }

  /// T44: republishes each channel's rendezvous record every
  /// [_rendezvousRepublishInterval] (records rotate under the UTC-day key and
  /// expire after 48 h; the short interval also heals a dropped best-effort
  /// store). A change-driven publish (`_publishRendezvousIfChanged`) refreshes
  /// the timestamp too, so this covers idle channels and never-published ones.
  void _republishDueRendezvousRecords() {
    final now = DateTime.now();
    // Evict record-lookup ack tags whose answer never arrived (a lost packet).
    _recordLookupTagCreatedAt.removeWhere((tagHex, created) {
      if (now.difference(created) <= _recordLookupTtl) return false;
      _recordLookupTags.remove(tagHex);
      return true;
    });
    // No relay nodes (e.g. an isolated single-node network) → rendezvous
    // publishing is inapplicable; stay dormant so it never competes with the
    // mailbox register/fetch path.
    if (!_hasRendezvousRelays) return;
    // Self-throttle the sweep: it is driven by both the fast poll cycle and the
    // renewal timer, but rendezvous republishing must never compete with the
    // critical mailbox register/fetch path (a busy sweep during the fragile
    // pairing window delayed OH confirmation and dropped the first deposit).
    if (_lastRepublishSweep != null &&
        now.difference(_lastRepublishSweep!) < _rendezvousSweepInterval) {
      return;
    }
    _lastRepublishSweep = now;
    for (final channelId in _rendezvous.channels.toList()) {
      // Re-derive the own-OH projection first: after a respawn or an app
      // restart the handles came back through restoreOutboundHandle, which is
      // not a publish trigger, and buildSignedStore returns null for an empty
      // own-OH list — the sweep would publish nothing at all. Cheap and
      // idempotent; it does not itself trigger a publish.
      refreshRendezvousOwnOhs(channelId);
      final last = _lastRendezvousPublish[channelId];
      // Never-published channels (hops not yet ready at registration) retry
      // every call; published ones refresh at [_rendezvousRepublishInterval].
      // record_store is a cheap, best-effort single packet with no ack, so a
      // dropped store (e.g. a transient "no route" before the graph settles)
      // is only recovered by republishing — the interval is short enough to
      // heal such losses well within the 48 h record TTL.
      if (last != null && now.difference(last) < _rendezvousRepublishInterval) {
        continue;
      }
      // _publishRendezvous stamps _lastRendezvousPublish only on a real send.
      unawaited(_publishRendezvous(channelId));
    }
  }

  /// How often an unchanged rendezvous record is refreshed into the DHT.
  /// record_store is fire-and-forget AND _publishRendezvous stamps the publish
  /// on send (not on arrival), so this periodic refresh is the only heal for a
  /// store dropped in transit — the interval IS the worst-case blind window
  /// after such a loss. Stretching it to 30 min for cadence privacy (T47b) was
  /// tried 2026-07-22 and reverted: the t44 heal E2E showed a dropped first
  /// store then leaves the channel undiscoverable for the whole window. The
  /// observability trade-off (record-holding nodes see an opaque per-channel
  /// publish cadence) is documented in the spec and accepted.
  static const Duration _rendezvousRepublishInterval = Duration(minutes: 3);

  /// Minimum spacing between full republish sweeps, independent of how often
  /// the poll cycle / renewal timer call in.
  static const Duration _rendezvousSweepInterval = Duration(seconds: 30);
  DateTime? _lastRepublishSweep;

  final Map<String, DateTime> _lastRendezvousPublish = {};

  /// Current poll cadence: fast while a conversation is active, slow when
  /// idle (T27).
  Duration get _pollInterval =>
      DateTime.now().difference(_lastChatActivity) <= pollActivityWindow
      ? activePollInterval
      : idlePollInterval;

  /// (Re-)schedules the next regular poll cycle in [delay]. Cycles run at a
  /// fixed rate: each cycle's duration is subtracted from the then-current
  /// [_pollInterval] (never below [minPollGap]), so slow cycles do not
  /// stretch the effective cadence.
  void _schedulePoll(Duration delay) {
    if (!_pollingEnabled) return;
    _nextPollAt = DateTime.now().add(delay);
    _armPollTimer();
  }

  /// T167: the poll-start budget at [now] (see [_pollCreditMicros]).
  int _pollCredit(int nowMicros) {
    final at = _pollCreditAtMicros;
    final cap = pollBurst * pollStartRefill.inMicroseconds;
    if (at == null) return cap;
    return min(cap, _pollCreditMicros + (nowMicros - at));
  }

  /// T167: how long the next cycle start must wait for budget. Zero while
  /// budget is left: up to [pollBurst] cycles can run back to back, so
  /// Notifies that cluster (a message, its ACKs, a second message) are each
  /// fetched at once. Once the budget is spent, at most one cycle starts per
  /// [pollStartRefill]: whatever drives the poll (a stream of Notifies, a
  /// stream of follow-ups), it cannot spin, and over any window T at most
  /// [pollBurst] + T / [pollStartRefill] cycles start. The regular cadence
  /// (full cycles ≥ [minPollGap] apart) never runs short of budget.
  Duration _pollStartDelay(int nowMicros) {
    final missing = pollStartRefill.inMicroseconds - _pollCredit(nowMicros);
    return missing <= 0 ? Duration.zero : Duration(microseconds: missing);
  }

  void _spendPollStart() {
    final now = _pollClock.elapsedMicroseconds;
    // Never below zero: a timer that fired a hair early must not carry debt.
    _pollCreditMicros = max(
      0,
      _pollCredit(now) - pollStartRefill.inMicroseconds,
    );
    _pollCreditAtMicros = now;
  }

  /// Arms the one poll timer for whichever comes first: the regular cycle at
  /// [_nextPollAt] or, with notified OHs pending, a follow-up fetch (T167).
  /// Both respect [_pollStartDelay]. If the regular cycle is due no later
  /// than the follow-up, it runs instead (it fetches every OH anyway).
  void _armPollTimer() {
    if (!_pollingEnabled) return;
    final now = DateTime.now();
    final nowMicros = _pollClock.elapsedMicroseconds;
    final earliest = now.add(_pollStartDelay(nowMicros));
    var due = _nextPollAt ?? now;
    var followUp = false;
    if (_pollFollowUpOhs.isNotEmpty) {
      final coalesceLeft =
          _pollFollowUpSinceMicros +
          notifyCoalesceDelay.inMicroseconds -
          nowMicros;
      final coalesced = now.add(Duration(microseconds: max(0, coalesceLeft)));
      final followUpAt = coalesced.isAfter(earliest) ? coalesced : earliest;
      if (followUpAt.isBefore(due)) {
        due = followUpAt;
        followUp = true;
      }
    }
    if (due.isBefore(earliest)) due = earliest;
    _pollingTimer?.cancel();
    _pollingTimer = Timer(
      due.difference(now),
      followUp ? _runFollowUpTick : _runRegularTick,
    );
  }

  /// Timer body of a regular cycle: runs it and schedules the next one.
  Future<void> _runRegularTick() async {
    // A cycle is still running (an outside _schedulePoll re-armed the timer
    // mid-cycle); its end re-arms the timer.
    if (_pollInProgress) return;
    final started = DateTime.now();
    _spendPollStart();
    _fullCycleInProgress = true;
    try {
      await _runPollCycle();
    } catch (e) {
      // Never let one bad cycle kill the loop — without this, an
      // exception escaping the cycle would end polling until restart.
      RpLog.info('RedPandaLightClient: poll cycle failed: $e');
    } finally {
      _fullCycleInProgress = false;
      final now = DateTime.now();
      final elapsed = now.difference(started);
      final interval = _pollInterval;
      _schedulePoll(
        elapsed >= interval - minPollGap ? minPollGap : interval - elapsed,
      );
    }
  }

  /// Timer body of a follow-up fetch (T167). Leaves [_nextPollAt] alone.
  Future<void> _runFollowUpTick() async {
    if (_pollInProgress) return;
    _spendPollStart();
    try {
      await _runFollowUpFetch();
    } catch (e) {
      RpLog.info('RedPandaLightClient: poll follow-up failed: $e');
    } finally {
      _armPollTimer();
    }
  }

  /// T167: fetches only the OHs whose Notify the previous cycle missed —
  /// none of the full cycle's maintenance (republish, oh_update resends, ACK
  /// expiry), which stays on the regular cadence.
  Future<void> _runFollowUpFetch() async {
    if (_pollInProgress) return;
    _pollInProgress = true;
    final started = DateTime.now();
    final targets = _inAskingOrder(
      _registeredOHs.where(
        (oh) => _pollFollowUpOhs.contains(_hexEncode(oh.ohId)),
      ),
    );
    _pollFollowUpOhs.clear();
    _startCycleFetchPhases(targets);
    var fetched = 0;
    try {
      for (final oh in targets) {
        fetched += await _fetchForCycle(oh, followUp: true);
      }
    } finally {
      _pollInProgress = false;
      _cycleFetchPhase.clear();
      RpLog.info(
        'RedPandaLightClient: poll follow-up fetched $fetched message(s) '
        'from ${targets.length} notified OH(s) in '
        '${DateTime.now().difference(started).inMilliseconds}ms',
      );
    }
  }

  /// Mailboxes with fewer unanswered fetches of their own are asked first,
  /// else in the order given (T233).
  List<OHRegistration> _inAskingOrder(Iterable<OHRegistration> ohs) {
    final ordered = ohs.toList();
    mergeSort<OHRegistration>(
      ordered,
      compare: (a, b) => _fetchesOf(a).count - _fetchesOf(b).count,
    );
    return ordered;
  }

  void _startCycleFetchPhases(List<OHRegistration> ohs) {
    _cycleFetchPhase
      ..clear()
      ..addEntries(
        ohs.map(
          (oh) => MapEntry(_hexEncode(oh.ohId), _CycleFetchPhase.pending),
        ),
      );
  }

  /// One OH's fetch inside a cycle: tracks its [_CycleFetchPhase], hands the
  /// messages to the app and returns how many there were. Never throws.
  Future<int> _fetchForCycle(OHRegistration oh, {bool followUp = false}) async {
    final ohHex = _hexEncode(oh.ohId);
    _cycleFetchPhase[ohHex] = _CycleFetchPhase.inFlight;
    try {
      final missedAt = _missedNotifyAt.remove(ohHex);
      final messages = await fetchMessages(oh);
      if (missedAt != null) {
        RpLog.debug(
          'RedPandaLightClient: Notify wait: fetched '
          '${messages.length} item(s) '
          '${DateTime.now().difference(missedAt).inMilliseconds}ms after '
          'a Notify that arrived mid-cycle',
        );
      }
      if (messages.isNotEmpty) {
        // The partner is active — keep the fast cadence going (T27).
        _lastChatActivity = DateTime.now();
        // T167 diagnostics: ties fetched mail to its OH (and Notify).
        RpLog.debug(
          'RedPandaLightClient: Poll fetch: ${messages.length} item(s) for '
          'OH $ohHex (${followUp ? 'follow-up' : 'full cycle'})',
        );
      }
      _handOn(messages);
      return messages.length;
    } catch (e) {
      RpLog.info('RedPandaLightClient: Polling error: $e');
      _emitFetchStatus(oh, false, 'error: $e');
      return 0;
    } finally {
      _cycleFetchPhase[ohHex] = _CycleFetchPhase.done;
    }
  }

  void _handOn(List<DecryptedMessage> messages) {
    if (!_batches.enabled) messages.forEach(_emitState);
  }

  /// Records chat activity (own send / fresh registration) so the poll loop
  /// switches to [activePollInterval], and pulls an already-scheduled slow
  /// poll forward so the faster cadence takes effect immediately. A cycle
  /// that is currently running reschedules itself with the fresh interval
  /// when it completes.
  void _notePollActivity() {
    _lastChatActivity = DateTime.now();
    final next = _nextPollAt;
    if (_pollingEnabled &&
        !_fullCycleInProgress &&
        (next == null ||
            next.isAfter(DateTime.now().add(activePollInterval)))) {
      _schedulePoll(activePollInterval);
    }
  }

  @visibleForTesting
  Future<void> runPollCycleForTesting() => _runPollCycle();

  /// A set learned from the contact or its record.
  @visibleForTesting
  bool learnCounterpartSetForTesting(
    String channelId,
    List<OHDescriptor> descriptors,
  ) => _replaceCounterpartOhSet(channelId, descriptors);

  Future<void> _runPollCycle() async {
    if (_pollInProgress) return; // previous cycle still running
    _pollInProgress = true;
    final started = DateTime.now();
    var fetched = 0;
    // T167: OHs with a missed Notify go first; this cycle covers them, so
    // the pending follow-up is dropped.
    final snapshot = [
      ..._inAskingOrder(
        _registeredOHs.where(
          (oh) => _pollFollowUpOhs.contains(_hexEncode(oh.ohId)),
        ),
      ),
      ..._inAskingOrder(
        _registeredOHs.where(
          (oh) => !_pollFollowUpOhs.contains(_hexEncode(oh.ohId)),
        ),
      ),
    ];
    _pollFollowUpOhs.clear();
    _startCycleFetchPhases(snapshot);
    try {
      for (final oh in snapshot) {
        fetched += await _fetchForCycle(oh);
      }
      // T44: (re)publish rendezvous records that are due or that never got a
      // publish through (e.g. no garlic hops were known at registration time).
      _republishDueRendezvousRecords();
      // T42/T111: keep every known channel topped up to [ohRedundancy] own
      // mailboxes. This used to be driven from `chat_screen.build`, so the
      // invariant only held while a chat was on screen and a retry needed a
      // widget rebuild. The worker owns its own mailbox set, and this is the
      // one place where the preconditions (verified peers with a discovered
      // node id) actually appear.
      //
      // NOT awaited, like [checkAndRenewExpiringHandles]: a top-up performs
      // real OH registrations, and the cycle's completion gates when the next
      // fetch loop may run (and `_notePollActivity`'s pull-forward). Blocking
      // delivery latency on background maintenance would work against the
      // ≤10 s goal. [sweepOhRedundancy] guards its own re-entry.
      unawaited(
        sweepOhRedundancy().catchError((Object e) {
          RpLog.info('RedPandaLightClient: OH redundancy sweep failed: $e');
        }),
      );
      // T21: re-send pending failover announcements until their send
      // budget is used up.
      for (final channelId in List.of(_pendingOhUpdates.keys)) {
        try {
          await _sendPendingOhUpdate(channelId);
        } catch (e) {
          RpLog.info(
            'RedPandaLightClient: oh_update announce retry failed: $e',
          );
        }
      }
      // MS05: prune session tags whose RGB expired long ago (48h).
      for (final channelId in _sessionTagStore.cleanup()) {
        _emitGarlicSession(channelId);
      }
      // MS06: sends whose R-ACK never arrived — score the involved hops
      // down and tell the app layer so it can re-send over fresh hops.
      _reapExpiredAcks();
      for (final channelId in _lostSearch.takeDue()) {
        unawaited(
          _lookupRendezvous(channelId, includeYesterday: true).then((sent) {
            // Offline or throttled it stays due.
            if (sent > 0) _lostSearch.looked(channelId);
          }),
        );
      }
    } finally {
      _pollInProgress = false;
      _cycleFetchPhase.clear();
      // Cadence telemetry (T27): counts and durations only — no handle or
      // channel identifiers, safe for field logging.
      RpLog.info(
        'RedPandaLightClient: poll cycle fetched $fetched message(s) from '
        '${_registeredOHs.length} OH(s) in '
        '${DateTime.now().difference(started).inMilliseconds}ms '
        '(interval ${_pollInterval.inSeconds}s)',
      );
      _diagMaybeFlushFetchSummary();
    }
  }

  /// MS06: sends whose R-ACK never arrived within [ackTimeout] — score the
  /// involved hops down and tell the app layer so it can re-send over fresh
  /// hops. Runs once per poll cycle; [nowMs] only for tests.
  void _reapExpiredAcks([int? nowMs]) {
    final expired = _ackTagStore.takeExpired(ackTimeout, nowMs: nowMs);
    for (final entry in expired) {
      // A side receipt which is missing blames nobody and re-sends nothing.
      if (entry.isSide) {
        entry.way!.attempt.result(entry.way!.index);
        continue;
      }
      _nodeScorer.recordFailure(entry.hopNodeIdsHex);
      RpDiag.emit(DiagEvt.ackTimeout, {
        DiagKey.msg: entry.messageIdHex,
        DiagKey.channel: entry.channelId,
        DiagKey.waitedMs:
            (nowMs ?? DateTime.now().millisecondsSinceEpoch) - entry.sentAtMs,
        DiagKey.hops: entry.hopNodeIdsHex,
      });
      // MS08: an unconfirmed rotation box simply stays pending — the
      // periodic retry re-sends it; no message status to update.
      if (entry.isRotation) continue;
      entry.way?.attempt.result(entry.way!.index);
      _emitState(
        RoutingAckUpdate.timeout(
          channelId: entry.channelId,
          messageIdHex: entry.messageIdHex,
          memberIdHex: entry.memberIdHex,
        ),
      );
      RpLog.info(
        'RedPandaLightClient: no R-ACK for message '
        '${entry.messageIdHex} within ${ackTimeout.inSeconds}s',
      );
    }
    if (expired.isNotEmpty) {
      _emitNodeScores();
    }
  }

  /// Runs the R-ACK expiry as of [nowMs] (tests only — the poll cycle runs
  /// it with the real clock).
  @visibleForTesting
  void reapExpiredAcksForTesting(int nowMs) => _reapExpiredAcks(nowMs);

  /// DEBUG ONLY: Get current peer stats
  List<PeerStats> getDebugPeerStats() {
    return _peerRepository.getBestPeers(100);
  }

  /// Asks every encrypted connection for a fresh peer list. Peers are
  /// normally requested once per connection; this speeds up garlic hop
  /// candidate discovery (MS04) when the network is still settling.
  void requestPeerLists() {
    for (final peer in _peers.values.where((p) => p.isEncryptionActive)) {
      peer.requestPeerList();
    }
  }
}

/// Mutable in-memory state of one registered group (Frontend MS08): the
/// member list, the own group identity, the crypto session and the
/// buffered/undelivered payloads. Snapshotted into [GroupStateUpdate]s for
/// on-device persistence.
class _GroupState {
  final String groupId;
  final String myMemberIdHex;

  /// Keys, list, queued changes and boxes to send.
  final GroupLedger ledger;

  /// Buffered unknown-epoch items (Decision 10).
  final List<Uint8List> pendingItems;

  /// Of those held back although their keys are here: the record of the keys.
  final Map<Uint8List, String> heldUnder = Map.identity();
  bool bufferTried = false;

  String get label => ledger.label;
  List<GroupMemberInfo> get members => ledger.members;
  GroupCryptoSession get session => ledger.session;

  /// Changes asked for here, and how many of them the last successful fetch
  /// of the own mailbox began after. In memory, like what follows.
  int requests = 0;
  int fetched = -1;
  int fetchOks = 0;

  /// The requests a call waits for, and the answers to them.
  final Set<int> awaited = {};
  final Map<int, GroupChangeResult> outcomes = {};

  /// The highest revision of the state the app has named as stored.
  int storedRevision = 0;

  /// When a notice or passed-on box goes out again.
  final Map<(String, String), DateTime> nextTry = {};

  /// A new rotation for oversize boxes was refused as too large.
  bool tooLargeToRotate = false;

  // T234, in memory.

  /// Own mailbox announcement in progress.
  _MailboxAnnouncement? announcement;

  _GroupState({
    required this.groupId,
    required this.myMemberIdHex,
    required this.ledger,
    required this.pendingItems,
  });
}

/// One encrypted mailbox announcement and who has confirmed it.
class _MailboxAnnouncement {
  _MailboxAnnouncement(this.key, this.payload, this.ohId, this.ohEndpoint);

  /// Epoch, mailbox id and host it was encrypted for.
  final String key;
  final Uint8List payload;
  final List<int> ohId;
  final String ohEndpoint;
  final Set<String> confirmedBy = {};

  /// When it is sent again, and the pause after that.
  DateTime? nextSendAt;
  Duration pause = const Duration(minutes: 1);
}

/// A single counterpart OH mailbox in the deposit fan-out set (T42): the id a
/// FlaschenpostPut is addressed to, plus the host endpoint (used for garlic
/// hop exclusion and status display). The auth public key is not needed to
/// deposit; it tells whether the id is derived from it (T234).
class _CounterpartOh {
  final List<int> ohId;
  final String? endpoint;
  final List<int>? authPublicKey;
  _CounterpartOh({required this.ohId, this.endpoint, this.authPublicKey});

  /// A mailbox of an earlier app version: a path to it ends at its host. Without
  /// a known key (the bare id of a QR code) it counts as derived.
  late final bool isPrevious = switch (authPublicKey) {
    null => false,
    final key => OHRegistration.formOf(ohId, key) == MailboxForm.earlier,
  };
}

/// T160: a rendezvous publish held until the lookup that must precede it has
/// answered, correlated by the lookups' ack tags (registered before each
/// packet leaves). Only a FOUND record for TODAY's key — the record the held
/// write replaces — releases it ([done]). Otherwise the publish waits
/// [RendezvousTiming.prePublishHoldMax], then up to as long again for any
/// answer for today's key ([any]), and only without one asks again (T239):
///
/// - a record found under yesterday's key is merged but is not what the
///   node keeps under today's key: releasing on it would write yesterday's
///   (older) creator entry over today's newer one (review 2/Q3);
/// - "no record" never releases. The published node answers a second lookup
///   for the same key within 30 s with an immediate, false "no record"
///   (the `KademliaSearchJob` anti-loop blacklist, fixed in redpandaj
///   `8f6268f`, not yet deployed), and the dense pairing schedule plus both
///   parties' reads produce exactly such repeats. Releasing on it let the
///   joiner write itself alone over the creator's record (lab `r1-local-1`).
///   A genuine "no record" comes only after the node's DHT search times
///   out (5–7 s), usually after the first wait; it ends the later ones.
class _PrePublishHold {
  final Completer<void> done = Completer<void>();

  /// Completed by every answer to a decisive lookup, and with [done].
  final Completer<void> any = Completer<void>();
  final Set<String> _decisive = {};
  final Set<String> _tracked = {};

  void track(String tagHex, {required bool decisive}) {
    _tracked.add(tagHex);
    if (decisive) _decisive.add(tagHex);
  }

  /// Releases the hold without an answer (disconnect).
  void release() {
    if (!done.isCompleted) done.complete();
    if (!any.isCompleted) any.complete();
  }

  void answered(String? tagHex, {required bool found}) {
    if (tagHex == null || !_decisive.contains(tagHex)) return;
    if (found) release();
    if (!any.isCompleted) any.complete();
  }

  bool _reasked = false;

  /// True (once per hold) when [tagHex] is a NON-decisive lookup of this
  /// hold — the caller then asks today's key once more.
  bool claimTodayReask(String? tagHex) {
    if (_reasked || done.isCompleted || tagHex == null) return false;
    if (_decisive.contains(tagHex) || !_tracked.contains(tagHex)) return false;
    _reasked = true;
    return true;
  }
}

/// A queued in-band announcement of the sender's own mailbox set (T21
/// failover / T42 multi-OH). [descriptorsJson] is a JSON ARRAY of OHDescriptor
/// maps (T42, breaking — the pre-T42 single-object form is no longer sent).
/// The message id stays stable across the re-sends so the partner
/// deduplicates.
class _PendingOhUpdate {
  final Uint8List messageId;
  final String descriptorsJson;

  /// How many successful sends are left before the announce is considered
  /// delivered (best effort — a single garlic one-shot can die on a dead
  /// relay hop, see T41).
  int remainingSends = 3;

  /// Attempts without a way to the counterpart's mailboxes that do not count
  /// (T234), well below [RatchetSession.maxSkip].
  int freeSends = 20;

  _PendingOhUpdate({required this.messageId, required this.descriptorsJson});
}

/// The FIFO matchers of one connection.
class _PeerResponses {
  _PeerResponses(Duration Function() elapsed)
    : registers = _ResponseQueue(elapsed),
      subscribes = _ResponseQueue(elapsed),
      fetches = _ResponseQueue(elapsed),
      acks = _ResponseQueue(elapsed);

  final _ResponseQueue registers;
  final _ResponseQueue subscribes;
  final _ResponseQueue fetches;
  final _ResponseQueue acks;

  /// Whether no answer is waited for.
  bool get idle =>
      registers.idle && subscribes.idle && fetches.idle && acks.idle;

  /// The connection is gone, and with it every response it still owed.
  void close() {
    registers.close();
    subscribes.close();
    fetches.close();
    acks.close();
  }
}

/// Unanswered fetches in a row, of one mailbox or of one node, and the pause
/// in asking that follows from the [threshold]th on: 30 s, doubling up to the
/// cap given (a mailbox also pauses after the second, see
/// [_MailboxFetches.secondTimeoutPause]). An answer ends both. A lost
/// connection to the node and opening the app (at most once per
/// [RedPandaLightClient.resumeLiftInterval]) end the pauses but keep the
/// counts; a fetch left unanswered on a connection from before such an opening
/// counts and does not pause.
class _Unanswered {
  static const int threshold = 3;
  static const Duration hostPauseCap = Duration(seconds: 60);
  static const Duration mailboxPauseCap = Duration(seconds: 300);

  int count = 0;
  Duration _until = Duration.zero;

  /// Of a node: the number of its latest unanswered fetch.
  int latest = 0;

  void note(Duration now, Duration cap) {
    if (++count < threshold) return;
    final pause =
        const Duration(seconds: 30) * (1 << min(count - threshold, 4));
    _until = now + (pause < cap ? pause : cap);
  }

  void pauseFor(Duration now, Duration pause) => _until = now + pause;

  bool isPaused(Duration now) => now < _until;

  /// Ends the pause; the next unanswered fetch starts one again.
  void resume() => _until = Duration.zero;

  void answered() {
    count = 0;
    resume();
  }
}

/// [_Unanswered] of one mailbox, and what else its next fetch depends on.
class _MailboxFetches extends _Unanswered {
  /// Items to ask for.
  int batch = RedPandaLightClient.fetchBatchLimit;

  /// The size that failed first since an answer; until [ceilingUntil], [batch]
  /// does not grow up to it.
  int ceiling = 0;
  Duration ceilingUntil = Duration.zero;
  static const Duration ceilingLifetime = Duration(minutes: 10);

  /// Pause after the second unanswered fetch in a row.
  static const Duration secondTimeoutPause = Duration(seconds: 20);

  /// [_Unanswered.latest] of its node when a fetch last counted towards the
  /// failover.
  int countedFetch = 0;

  /// Until when its host being away is our own redial.
  Duration? redialUntil;

  /// To be fetched as soon as its host is connected.
  bool awaitsHost = false;

  /// Follow-ups for more items since an answer that had no more.
  int followUps = 0;

  /// How long a mailbox rests after items came for which no key is known.
  static const Duration keylessPause = Duration(minutes: 10);
  Duration? keylessUntil;
}

/// FIFO matcher for one response command on one connection (the node answers
/// in request order).
///
/// A request that gave up waiting on a connection that stays calls [abandon]
/// (fetches and registrations drop the connection instead); its response,
/// should it still arrive within [lateResponseWindow], is then consumed and
/// dropped instead of being misattributed to the next request in the queue.
/// After that the response counts as lost, so it cannot swallow a later one.
class _ResponseQueue {
  _ResponseQueue(this._elapsed);

  static const Duration lateResponseWindow = Duration(seconds: 30);

  final Duration Function() _elapsed;
  final Queue<Completer<List<int>>> _pending = Queue();

  /// When each abandoned request was given up, oldest first.
  final Queue<Duration> _abandoned = Queue();

  bool _closed = false;

  /// Whether no answer is waited for.
  bool get idle => _pending.isEmpty;

  /// Enqueues and returns a completer for the next response. On a closed
  /// queue it has already failed like a timeout.
  Completer<List<int>> register() {
    final completer = Completer<List<int>>();
    // It may fail before the caller listens.
    completer.future.ignore();
    _pending.add(completer);
    if (_closed) close();
    return completer;
  }

  /// Marks [completer]'s response as no longer awaited (e.g. timeout).
  void abandon(Completer<List<int>> completer) {
    _expire();
    if (_pending.remove(completer)) {
      _abandoned.add(_elapsed());
    }
  }

  /// Routes [payload] to the oldest waiting completer, honoring abandoned
  /// slots first.
  void handle(List<int> payload) {
    _expire();
    if (_abandoned.isNotEmpty) {
      _abandoned.removeFirst();
      return;
    }
    while (_pending.isNotEmpty) {
      final completer = _pending.removeFirst();
      if (!completer.isCompleted) {
        completer.complete(payload);
        return;
      }
    }
  }

  void _expire() {
    final now = _elapsed();
    while (_abandoned.isNotEmpty &&
        now - _abandoned.first >= lateResponseWindow) {
      _abandoned.removeFirst();
    }
  }

  /// Ends every wait as a timeout would.
  void close() {
    _closed = true;
    while (_pending.isNotEmpty) {
      _pending.removeFirst().completeError(
        TimeoutException('connection closed'),
      );
    }
    _abandoned.clear();
  }
}

/// Shape of the reply path embedded in an outgoing message (see
/// [RedPandaLightClient.lastOwnRgbShape]).
enum OwnReplyPathShape {
  /// Relays closed by our own mailbox host (T162).
  hostClosed,

  /// Relays only, ending at the last relay (pre-T162 shape).
  open,

  /// No reply path attached.
  none,
}

/// The route a [RedPandaLightClient.sendMessage] payload takes (T162 G1).
enum _RouteKind { viaRgb, forward, none }

/// T167: where a poll cycle stands with one OH (see `_cycleFetchPhase`).
enum _CycleFetchPhase { pending, inFlight, done }

/// Counters behind the per-minute `fetch.summary` diagnostics event (T180).
class _DiagFetchStats {
  static const int windowMs = 60000;
  static const int heartbeatMs = 15 * 60000;

  /// Start of the current window; null until the first check.
  int? sinceMs;
  int polls = 0;
  int ok = 0;
  int failures = 0;
  int items = 0;
  int notifies = 0;

  /// Whether a summary is due: at least a minute since the last one and
  /// something [interesting] happened, or the heartbeat period passed.
  bool due(int nowMs, {required bool interesting}) {
    final since = sinceMs;
    if (since == null || nowMs < since) {
      reset(nowMs);
      return false;
    }
    final age = nowMs - since;
    return age >= heartbeatMs || (interesting && age >= windowMs);
  }

  void reset(int nowMs) {
    sinceMs = nowMs;
    polls = 0;
    ok = 0;
    failures = 0;
    items = 0;
    notifies = 0;
  }
}

/// The verdict on one fetched mail item, for its `fetch.item` event (T180).
class _DiagItem {
  String kind = 'unknown';
  String? msg;
  String? outcome;
  String? reason;

  void accept() => outcome = 'accepted';

  void drop(String why) {
    outcome = 'dropped';
    reason = why;
  }

  /// [dropReason] null = accepted.
  void finish(String? dropReason) =>
      dropReason == null ? accept() : drop(dropReason);
}

/// What the items of one fetch add up to.
class _FetchRun {
  _FetchRun(this.group, this.encKey, this.gone);

  final _GroupState? group;
  final List<int>? encKey;

  /// Whether the group or channel was removed meanwhile.
  final bool Function() gone;

  final messages = <DecryptedMessage>[];
  final pairings = <PairingReceived>[];
  final ackedMessageIds = <Uint8List>[];
  final ackedGroupMessageIds = <Uint8List>[];
  RatchetSession? session;
  bool ratchetAdvanced = false;
  int pieces = 0;
  int piecesDropped = 0;
  bool garlicStateChanged = false;

  /// The name of the newest accepted message that has one.
  String? peerName;

  void takeName(ChannelMessage message) {
    final name = message.senderName;
    if (name != null &&
        name.isNotEmpty &&
        utf8.encode(name).length <= maxSenderNameBytes) {
      peerName = name;
    }
  }
}
