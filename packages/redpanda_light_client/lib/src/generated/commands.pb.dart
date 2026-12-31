// This is a generated file - do not edit.
//
// Generated from commands.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:fixnum/fixnum.dart' as $fixnum;
import 'package:protobuf/protobuf.dart' as $pb;

import 'crypto.pb.dart' as $0;

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

class KademliaIdProto extends $pb.GeneratedMessage {
  factory KademliaIdProto({
    $core.List<$core.int>? keyBytes,
  }) {
    final result = KademliaIdProto._();
    if (keyBytes != null) result.keyBytes = keyBytes;
    return result;
  }

  KademliaIdProto._();

  factory KademliaIdProto.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KademliaIdProto()..mergeFromBuffer(data, registry);
  factory KademliaIdProto.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KademliaIdProto()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'KademliaIdProto',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'im.redpanda.proto'),
      createEmptyInstance: KademliaIdProto.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'keyBytes', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KademliaIdProto clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KademliaIdProto copyWith(void Function(KademliaIdProto) updates) =>
      super.copyWith((message) => updates(message as KademliaIdProto))
          as KademliaIdProto;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use KademliaIdProto() / KademliaIdProto.new instead')
  static KademliaIdProto create() => KademliaIdProto._();
  static $pb.GeneratedMessage $_createMessage() => KademliaIdProto._();
  @$core.override
  KademliaIdProto createEmptyInstance() => KademliaIdProto._();
  @$core.pragma('dart2js:noInline')
  static KademliaIdProto getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<KademliaIdProto>(
          KademliaIdProto.$_createMessage);
  static KademliaIdProto? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get keyBytes => $_getN(0);
  @$pb.TagNumber(1)
  set keyBytes($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasKeyBytes() => $_has(0);
  @$pb.TagNumber(1)
  void clearKeyBytes() => $_clearField(1);
}

class NodeIdProto extends $pb.GeneratedMessage {
  factory NodeIdProto({
    $core.List<$core.int>? publicKeyBytes,
  }) {
    final result = NodeIdProto._();
    if (publicKeyBytes != null) result.publicKeyBytes = publicKeyBytes;
    return result;
  }

  NodeIdProto._();

  factory NodeIdProto.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      NodeIdProto()..mergeFromBuffer(data, registry);
  factory NodeIdProto.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      NodeIdProto()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'NodeIdProto',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'im.redpanda.proto'),
      createEmptyInstance: NodeIdProto.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'publicKeyBytes', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  NodeIdProto clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  NodeIdProto copyWith(void Function(NodeIdProto) updates) =>
      super.copyWith((message) => updates(message as NodeIdProto))
          as NodeIdProto;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use NodeIdProto() / NodeIdProto.new instead')
  static NodeIdProto create() => NodeIdProto._();
  static $pb.GeneratedMessage $_createMessage() => NodeIdProto._();
  @$core.override
  NodeIdProto createEmptyInstance() => NodeIdProto._();
  @$core.pragma('dart2js:noInline')
  static NodeIdProto getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<NodeIdProto>(
          NodeIdProto.$_createMessage);
  static NodeIdProto? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get publicKeyBytes => $_getN(0);
  @$pb.TagNumber(1)
  set publicKeyBytes($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPublicKeyBytes() => $_has(0);
  @$pb.TagNumber(1)
  void clearPublicKeyBytes() => $_clearField(1);
}

class PeerInfoProto extends $pb.GeneratedMessage {
  factory PeerInfoProto({
    $core.String? ip,
    $core.int? port,
    NodeIdProto? nodeId,
    $core.List<$core.int>? encryptionPublicKey,
    $core.List<$core.int>? fingerprint,
    $fixnum.Int64? bundleSeq,
  }) {
    final result = PeerInfoProto._();
    if (ip != null) result.ip = ip;
    if (port != null) result.port = port;
    if (nodeId != null) result.nodeId = nodeId;
    if (encryptionPublicKey != null)
      result.encryptionPublicKey = encryptionPublicKey;
    if (fingerprint != null) result.fingerprint = fingerprint;
    if (bundleSeq != null) result.bundleSeq = bundleSeq;
    return result;
  }

  PeerInfoProto._();

  factory PeerInfoProto.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PeerInfoProto()..mergeFromBuffer(data, registry);
  factory PeerInfoProto.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PeerInfoProto()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PeerInfoProto',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'im.redpanda.proto'),
      createEmptyInstance: PeerInfoProto.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'ip')
    ..aI(2, _omitFieldNames ? '' : 'port')
    ..aOM<NodeIdProto>(3, _omitFieldNames ? '' : 'nodeId',
        subBuilder: NodeIdProto.$_createMessage)
    ..a<$core.List<$core.int>>(
        4, _omitFieldNames ? '' : 'encryptionPublicKey', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        5, _omitFieldNames ? '' : 'fingerprint', $pb.PbFieldType.OY)
    ..a<$fixnum.Int64>(
        6, _omitFieldNames ? '' : 'bundleSeq', $pb.PbFieldType.OU6,
        defaultOrMaker: $fixnum.Int64.ZERO)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PeerInfoProto clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PeerInfoProto copyWith(void Function(PeerInfoProto) updates) =>
      super.copyWith((message) => updates(message as PeerInfoProto))
          as PeerInfoProto;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PeerInfoProto() / PeerInfoProto.new instead')
  static PeerInfoProto create() => PeerInfoProto._();
  static $pb.GeneratedMessage $_createMessage() => PeerInfoProto._();
  @$core.override
  PeerInfoProto createEmptyInstance() => PeerInfoProto._();
  @$core.pragma('dart2js:noInline')
  static PeerInfoProto getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PeerInfoProto>(
          PeerInfoProto.$_createMessage);
  static PeerInfoProto? _defaultInstance;

  @$pb.TagNumber(1)
  $core.String get ip => $_getSZ(0);
  @$pb.TagNumber(1)
  set ip($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasIp() => $_has(0);
  @$pb.TagNumber(1)
  void clearIp() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get port => $_getIZ(1);
  @$pb.TagNumber(2)
  set port($core.int value) => $_setSignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasPort() => $_has(1);
  @$pb.TagNumber(2)
  void clearPort() => $_clearField(2);

  @$pb.TagNumber(3)
  NodeIdProto get nodeId => $_getN(2);
  @$pb.TagNumber(3)
  set nodeId(NodeIdProto value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasNodeId() => $_has(2);
  @$pb.TagNumber(3)
  void clearNodeId() => $_clearField(3);
  @$pb.TagNumber(3)
  NodeIdProto ensureNodeId() => $_ensure(2);

  /// MS04: 32-byte X25519 encryption public key of the node, so clients can pick
  /// garlic hops without importing the full 64-byte node_id export (it duplicates
  /// bytes 32..63 of node_id and is only set when node_id is known).
  @$pb.TagNumber(4)
  $core.List<$core.int> get encryptionPublicKey => $_getN(3);
  @$pb.TagNumber(4)
  set encryptionPublicKey($core.List<$core.int> value) => $_setBytes(3, value);
  @$pb.TagNumber(4)
  $core.bool hasEncryptionPublicKey() => $_has(3);
  @$pb.TagNumber(4)
  void clearEncryptionPublicKey() => $_clearField(4);

  /// Fields 5 and 6 exist on protocol 24 only; on protocol 23 they are neither set nor read.
  /// On protocol 24 node_id and encryption_public_key stay empty and are ignored, the KademliaId
  /// of an entry is the first 20 bytes of its fingerprint, and an entry without ip has no address:
  /// it describes the sender itself or a node nobody can dial; its port is ignored. Such an entry
  /// is a hint of a key bundle and never something to dial. A fingerprint here is a hint and never a proof: only the
  /// handshake and a verified key bundle authenticate it. A fingerprint that is not 32 bytes long
  /// is treated as absent. On protocol 24 ip is an IP literal of at most 45 characters: a sender
  /// sends no longer one and a receiver skips an entry with a longer one.
  @$pb.TagNumber(5)
  $core.List<$core.int> get fingerprint => $_getN(4);
  @$pb.TagNumber(5)
  set fingerprint($core.List<$core.int> value) => $_setBytes(4, value);
  @$pb.TagNumber(5)
  $core.bool hasFingerprint() => $_has(4);
  @$pb.TagNumber(5)
  void clearFingerprint() => $_clearField(5);

  /// The highest seq of the fingerprint's key bundle the sender knows, 1 .. 2^63-1; 0 if not
  /// known. A hint as well.
  @$pb.TagNumber(6)
  $fixnum.Int64 get bundleSeq => $_getI64(5);
  @$pb.TagNumber(6)
  set bundleSeq($fixnum.Int64 value) => $_setInt64(5, value);
  @$pb.TagNumber(6)
  $core.bool hasBundleSeq() => $_has(5);
  @$pb.TagNumber(6)
  void clearBundleSeq() => $_clearField(6);
}

/// On protocol 24 a sender puts at most 200 entries into one list, and no more than fit the frame
/// limit of SEND_PEERLIST in the wire registry. Besides the sender's own, entries without ip are at
/// most a third of a list, and a list to a light client has no address of a node it names without
/// ip. A node gets half of its entries nearest to its own fingerprint (XOR of the first 20 bytes),
/// the rest by chance.
class SendPeerList extends $pb.GeneratedMessage {
  factory SendPeerList({
    $core.Iterable<PeerInfoProto>? peers,
  }) {
    final result = SendPeerList._();
    if (peers != null) result.peers.addAll(peers);
    return result;
  }

  SendPeerList._();

  factory SendPeerList.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendPeerList()..mergeFromBuffer(data, registry);
  factory SendPeerList.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SendPeerList()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SendPeerList',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'im.redpanda.proto'),
      createEmptyInstance: SendPeerList.$_createMessage)
    ..pPM<PeerInfoProto>(1, _omitFieldNames ? '' : 'peers',
        subBuilder: PeerInfoProto.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendPeerList clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SendPeerList copyWith(void Function(SendPeerList) updates) =>
      super.copyWith((message) => updates(message as SendPeerList))
          as SendPeerList;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SendPeerList() / SendPeerList.new instead')
  static SendPeerList create() => SendPeerList._();
  static $pb.GeneratedMessage $_createMessage() => SendPeerList._();
  @$core.override
  SendPeerList createEmptyInstance() => SendPeerList._();
  @$core.pragma('dart2js:noInline')
  static SendPeerList getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SendPeerList>(
          SendPeerList.$_createMessage);
  static SendPeerList? _defaultInstance;

  @$pb.TagNumber(1)
  $pb.PbList<PeerInfoProto> get peers => $_getList(0);
}

class Ping extends $pb.GeneratedMessage {
  factory Ping() => Ping._();

  Ping._();

  factory Ping.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Ping()..mergeFromBuffer(data, registry);
  factory Ping.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Ping()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Ping',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'im.redpanda.proto'),
      createEmptyInstance: Ping.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Ping clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Ping copyWith(void Function(Ping) updates) =>
      super.copyWith((message) => updates(message as Ping)) as Ping;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Ping() / Ping.new instead')
  static Ping create() => Ping._();
  static $pb.GeneratedMessage $_createMessage() => Ping._();
  @$core.override
  Ping createEmptyInstance() => Ping._();
  @$core.pragma('dart2js:noInline')
  static Ping getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Ping>(Ping.$_createMessage);
  static Ping? _defaultInstance;
}

class Pong extends $pb.GeneratedMessage {
  factory Pong() => Pong._();

  Pong._();

  factory Pong.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Pong()..mergeFromBuffer(data, registry);
  factory Pong.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Pong()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Pong',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'im.redpanda.proto'),
      createEmptyInstance: Pong.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Pong clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Pong copyWith(void Function(Pong) updates) =>
      super.copyWith((message) => updates(message as Pong)) as Pong;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Pong() / Pong.new instead')
  static Pong create() => Pong._();
  static $pb.GeneratedMessage $_createMessage() => Pong._();
  @$core.override
  Pong createEmptyInstance() => Pong._();
  @$core.pragma('dart2js:noInline')
  static Pong getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Pong>(Pong.$_createMessage);
  static Pong? _defaultInstance;
}

class RequestPeerList extends $pb.GeneratedMessage {
  factory RequestPeerList() => RequestPeerList._();

  RequestPeerList._();

  factory RequestPeerList.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RequestPeerList()..mergeFromBuffer(data, registry);
  factory RequestPeerList.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      RequestPeerList()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'RequestPeerList',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'im.redpanda.proto'),
      createEmptyInstance: RequestPeerList.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RequestPeerList clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  RequestPeerList copyWith(void Function(RequestPeerList) updates) =>
      super.copyWith((message) => updates(message as RequestPeerList))
          as RequestPeerList;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use RequestPeerList() / RequestPeerList.new instead')
  static RequestPeerList create() => RequestPeerList._();
  static $pb.GeneratedMessage $_createMessage() => RequestPeerList._();
  @$core.override
  RequestPeerList createEmptyInstance() => RequestPeerList._();
  @$core.pragma('dart2js:noInline')
  static RequestPeerList getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<RequestPeerList>(
          RequestPeerList.$_createMessage);
  static RequestPeerList? _defaultInstance;
}

class KademliaGet extends $pb.GeneratedMessage {
  factory KademliaGet({
    $core.int? jobId,
    KademliaIdProto? searchedId,
    $core.List<$core.int>? signerId,
  }) {
    final result = KademliaGet._();
    if (jobId != null) result.jobId = jobId;
    if (searchedId != null) result.searchedId = searchedId;
    if (signerId != null) result.signerId = signerId;
    return result;
  }

  KademliaGet._();

  factory KademliaGet.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KademliaGet()..mergeFromBuffer(data, registry);
  factory KademliaGet.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KademliaGet()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'KademliaGet',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'im.redpanda.proto'),
      createEmptyInstance: KademliaGet.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'jobId')
    ..aOM<KademliaIdProto>(2, _omitFieldNames ? '' : 'searchedId',
        subBuilder: KademliaIdProto.$_createMessage)
    ..a<$core.List<$core.int>>(
        3, _omitFieldNames ? '' : 'signerId', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KademliaGet clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KademliaGet copyWith(void Function(KademliaGet) updates) =>
      super.copyWith((message) => updates(message as KademliaGet))
          as KademliaGet;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use KademliaGet() / KademliaGet.new instead')
  static KademliaGet create() => KademliaGet._();
  static $pb.GeneratedMessage $_createMessage() => KademliaGet._();
  @$core.override
  KademliaGet createEmptyInstance() => KademliaGet._();
  @$core.pragma('dart2js:noInline')
  static KademliaGet getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<KademliaGet>(
          KademliaGet.$_createMessage);
  static KademliaGet? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get jobId => $_getIZ(0);
  @$pb.TagNumber(1)
  set jobId($core.int value) => $_setSignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasJobId() => $_has(0);
  @$pb.TagNumber(1)
  void clearJobId() => $_clearField(1);

  @$pb.TagNumber(2)
  KademliaIdProto get searchedId => $_getN(1);
  @$pb.TagNumber(2)
  set searchedId(KademliaIdProto value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasSearchedId() => $_has(1);
  @$pb.TagNumber(2)
  void clearSearchedId() => $_clearField(2);
  @$pb.TagNumber(2)
  KademliaIdProto ensureSearchedId() => $_ensure(1);

  /// Protocol 24: the 32-byte signer id of the searched record (see DhtRecord). A record is stored
  /// and searched by (location, signer_id). Protocol 23 neither sets nor reads it.
  @$pb.TagNumber(3)
  $core.List<$core.int> get signerId => $_getN(2);
  @$pb.TagNumber(3)
  set signerId($core.List<$core.int> value) => $_setBytes(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSignerId() => $_has(2);
  @$pb.TagNumber(3)
  void clearSignerId() => $_clearField(3);
}

class KademliaGetAnswer extends $pb.GeneratedMessage {
  factory KademliaGetAnswer({
    $core.int? ackId,
    $fixnum.Int64? timestamp,
    $core.List<$core.int>? publicKey,
    $core.List<$core.int>? content,
    $core.List<$core.int>? signature,
    DhtRecord? record,
  }) {
    final result = KademliaGetAnswer._();
    if (ackId != null) result.ackId = ackId;
    if (timestamp != null) result.timestamp = timestamp;
    if (publicKey != null) result.publicKey = publicKey;
    if (content != null) result.content = content;
    if (signature != null) result.signature = signature;
    if (record != null) result.record = record;
    return result;
  }

  KademliaGetAnswer._();

  factory KademliaGetAnswer.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KademliaGetAnswer()..mergeFromBuffer(data, registry);
  factory KademliaGetAnswer.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KademliaGetAnswer()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'KademliaGetAnswer',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'im.redpanda.proto'),
      createEmptyInstance: KademliaGetAnswer.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'ackId')
    ..aInt64(2, _omitFieldNames ? '' : 'timestamp')
    ..a<$core.List<$core.int>>(
        3, _omitFieldNames ? '' : 'publicKey', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        4, _omitFieldNames ? '' : 'content', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        5, _omitFieldNames ? '' : 'signature', $pb.PbFieldType.OY)
    ..aOM<DhtRecord>(6, _omitFieldNames ? '' : 'record',
        subBuilder: DhtRecord.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KademliaGetAnswer clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KademliaGetAnswer copyWith(void Function(KademliaGetAnswer) updates) =>
      super.copyWith((message) => updates(message as KademliaGetAnswer))
          as KademliaGetAnswer;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use KademliaGetAnswer() / KademliaGetAnswer.new instead')
  static KademliaGetAnswer create() => KademliaGetAnswer._();
  static $pb.GeneratedMessage $_createMessage() => KademliaGetAnswer._();
  @$core.override
  KademliaGetAnswer createEmptyInstance() => KademliaGetAnswer._();
  @$core.pragma('dart2js:noInline')
  static KademliaGetAnswer getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<KademliaGetAnswer>(
          KademliaGetAnswer.$_createMessage);
  static KademliaGetAnswer? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get ackId => $_getIZ(0);
  @$pb.TagNumber(1)
  set ackId($core.int value) => $_setSignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasAckId() => $_has(0);
  @$pb.TagNumber(1)
  void clearAckId() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get timestamp => $_getI64(1);
  @$pb.TagNumber(2)
  set timestamp($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasTimestamp() => $_has(1);
  @$pb.TagNumber(2)
  void clearTimestamp() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.List<$core.int> get publicKey => $_getN(2);
  @$pb.TagNumber(3)
  set publicKey($core.List<$core.int> value) => $_setBytes(2, value);
  @$pb.TagNumber(3)
  $core.bool hasPublicKey() => $_has(2);
  @$pb.TagNumber(3)
  void clearPublicKey() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.List<$core.int> get content => $_getN(3);
  @$pb.TagNumber(4)
  set content($core.List<$core.int> value) => $_setBytes(3, value);
  @$pb.TagNumber(4)
  $core.bool hasContent() => $_has(3);
  @$pb.TagNumber(4)
  void clearContent() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.List<$core.int> get signature => $_getN(4);
  @$pb.TagNumber(5)
  set signature($core.List<$core.int> value) => $_setBytes(4, value);
  @$pb.TagNumber(5)
  $core.bool hasSignature() => $_has(4);
  @$pb.TagNumber(5)
  void clearSignature() => $_clearField(5);

  @$pb.TagNumber(6)
  DhtRecord get record => $_getN(5);
  @$pb.TagNumber(6)
  set record(DhtRecord value) => $_setField(6, value);
  @$pb.TagNumber(6)
  $core.bool hasRecord() => $_has(5);
  @$pb.TagNumber(6)
  void clearRecord() => $_clearField(6);
  @$pb.TagNumber(6)
  DhtRecord ensureRecord() => $_ensure(5);
}

class KademliaStore extends $pb.GeneratedMessage {
  factory KademliaStore({
    $core.int? jobId,
    $fixnum.Int64? timestamp,
    $core.List<$core.int>? publicKey,
    $core.List<$core.int>? content,
    $core.List<$core.int>? signature,
    DhtRecord? record,
  }) {
    final result = KademliaStore._();
    if (jobId != null) result.jobId = jobId;
    if (timestamp != null) result.timestamp = timestamp;
    if (publicKey != null) result.publicKey = publicKey;
    if (content != null) result.content = content;
    if (signature != null) result.signature = signature;
    if (record != null) result.record = record;
    return result;
  }

  KademliaStore._();

  factory KademliaStore.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KademliaStore()..mergeFromBuffer(data, registry);
  factory KademliaStore.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      KademliaStore()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'KademliaStore',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'im.redpanda.proto'),
      createEmptyInstance: KademliaStore.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'jobId')
    ..aInt64(2, _omitFieldNames ? '' : 'timestamp')
    ..a<$core.List<$core.int>>(
        3, _omitFieldNames ? '' : 'publicKey', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        4, _omitFieldNames ? '' : 'content', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        5, _omitFieldNames ? '' : 'signature', $pb.PbFieldType.OY)
    ..aOM<DhtRecord>(6, _omitFieldNames ? '' : 'record',
        subBuilder: DhtRecord.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KademliaStore clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  KademliaStore copyWith(void Function(KademliaStore) updates) =>
      super.copyWith((message) => updates(message as KademliaStore))
          as KademliaStore;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use KademliaStore() / KademliaStore.new instead')
  static KademliaStore create() => KademliaStore._();
  static $pb.GeneratedMessage $_createMessage() => KademliaStore._();
  @$core.override
  KademliaStore createEmptyInstance() => KademliaStore._();
  @$core.pragma('dart2js:noInline')
  static KademliaStore getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<KademliaStore>(
          KademliaStore.$_createMessage);
  static KademliaStore? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get jobId => $_getIZ(0);
  @$pb.TagNumber(1)
  set jobId($core.int value) => $_setSignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasJobId() => $_has(0);
  @$pb.TagNumber(1)
  void clearJobId() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get timestamp => $_getI64(1);
  @$pb.TagNumber(2)
  set timestamp($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasTimestamp() => $_has(1);
  @$pb.TagNumber(2)
  void clearTimestamp() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.List<$core.int> get publicKey => $_getN(2);
  @$pb.TagNumber(3)
  set publicKey($core.List<$core.int> value) => $_setBytes(2, value);
  @$pb.TagNumber(3)
  $core.bool hasPublicKey() => $_has(2);
  @$pb.TagNumber(3)
  void clearPublicKey() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.List<$core.int> get content => $_getN(3);
  @$pb.TagNumber(4)
  set content($core.List<$core.int> value) => $_setBytes(3, value);
  @$pb.TagNumber(4)
  $core.bool hasContent() => $_has(3);
  @$pb.TagNumber(4)
  void clearContent() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.List<$core.int> get signature => $_getN(4);
  @$pb.TagNumber(5)
  set signature($core.List<$core.int> value) => $_setBytes(4, value);
  @$pb.TagNumber(5)
  $core.bool hasSignature() => $_has(4);
  @$pb.TagNumber(5)
  void clearSignature() => $_clearField(5);

  @$pb.TagNumber(6)
  DhtRecord get record => $_getN(5);
  @$pb.TagNumber(6)
  set record(DhtRecord value) => $_setField(6, value);
  @$pb.TagNumber(6)
  $core.bool hasRecord() => $_has(5);
  @$pb.TagNumber(6)
  void clearRecord() => $_clearField(6);
  @$pb.TagNumber(6)
  DhtRecord ensureRecord() => $_ensure(5);
}

/// DHT record of protocol 24 (only with the protocol-24 switch). Protocol 23 neither sets nor reads
/// it; protocol 24 neither sets nor reads timestamp, public_key, content and signature of
/// KademliaStore and KademliaGetAnswer, and ignores them if present. All integers are big endian.
///
///   kind      1 = channel record (secret = channel secret), 2 = mailbox announce (secret = oh_id)
///   location  = SHA-256("redpanda.dht.location.v24" || u8 kind || u32 day || secret)[0..20],
///               day = UTC days since 1970 of timestamp_ms; no key bytes in it
///   keys      the signer, a direct identity: exactly one key for each algorithm of the signature set
///               S-C, strictly ascending by alg_id. Its seed is
///               SHA-256("redpanda.dht.signer.v24" || u8 kind || u32 day || secret) with the day of
///               the location, expanded per algorithm as the registry says, with an empty label.
///               So a location and a signer id serve one day only.
///   tlv       = for each key: u16(alg_id) || u16(len) || key
///   signer_id = SHA-256("rp-direct-identity-v1" || tlv), 32 bytes
///   content   exactly values.limits.dhtChannelRecordBytes (kind 1) or dhtMailboxRecordBytes (kind 2)
///               of the crypto registry
///   signature rp-sig-v1 with context "dht record" over
///               u16(len tlv) || tlv || u8 kind || location || i64 timestamp_ms || content
///
/// The location does not prove the signer, so a record is stored and searched by
/// (location, signer_id): a record of another signer at the same location neither replaces nor hides
/// it, and the newest timestamp wins per pair.
///
/// A receiver rejects a record of any other kind (compared before the value is cut to u8), with a
/// location that is not 20 bytes long or with a negative timestamp, and a request whose signer_id is
/// not 32 bytes long. A node that stores a record cannot tell whether the location fits the day; who
/// searches knows the secret, computes both for the day and takes only a record with that location
/// and that signer.
class DhtRecord extends $pb.GeneratedMessage {
  factory DhtRecord({
    $core.int? kind,
    $core.List<$core.int>? location,
    $fixnum.Int64? timestampMs,
    $core.Iterable<$0.TypedKey>? keys,
    $core.List<$core.int>? content,
    $0.SignatureBlock? signature,
  }) {
    final result = DhtRecord._();
    if (kind != null) result.kind = kind;
    if (location != null) result.location = location;
    if (timestampMs != null) result.timestampMs = timestampMs;
    if (keys != null) result.keys.addAll(keys);
    if (content != null) result.content = content;
    if (signature != null) result.signature = signature;
    return result;
  }

  DhtRecord._();

  factory DhtRecord.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DhtRecord()..mergeFromBuffer(data, registry);
  factory DhtRecord.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      DhtRecord()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'DhtRecord',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'im.redpanda.proto'),
      createEmptyInstance: DhtRecord.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'kind', fieldType: $pb.PbFieldType.OU3)
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'location', $pb.PbFieldType.OY)
    ..aInt64(3, _omitFieldNames ? '' : 'timestampMs')
    ..pPM<$0.TypedKey>(4, _omitFieldNames ? '' : 'keys',
        subBuilder: $0.TypedKey.$_createMessage)
    ..a<$core.List<$core.int>>(
        5, _omitFieldNames ? '' : 'content', $pb.PbFieldType.OY)
    ..aOM<$0.SignatureBlock>(6, _omitFieldNames ? '' : 'signature',
        subBuilder: $0.SignatureBlock.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DhtRecord clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  DhtRecord copyWith(void Function(DhtRecord) updates) =>
      super.copyWith((message) => updates(message as DhtRecord)) as DhtRecord;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use DhtRecord() / DhtRecord.new instead')
  static DhtRecord create() => DhtRecord._();
  static $pb.GeneratedMessage $_createMessage() => DhtRecord._();
  @$core.override
  DhtRecord createEmptyInstance() => DhtRecord._();
  @$core.pragma('dart2js:noInline')
  static DhtRecord getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<DhtRecord>(DhtRecord.$_createMessage);
  static DhtRecord? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get kind => $_getIZ(0);
  @$pb.TagNumber(1)
  set kind($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasKind() => $_has(0);
  @$pb.TagNumber(1)
  void clearKind() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.List<$core.int> get location => $_getN(1);
  @$pb.TagNumber(2)
  set location($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasLocation() => $_has(1);
  @$pb.TagNumber(2)
  void clearLocation() => $_clearField(2);

  @$pb.TagNumber(3)
  $fixnum.Int64 get timestampMs => $_getI64(2);
  @$pb.TagNumber(3)
  set timestampMs($fixnum.Int64 value) => $_setInt64(2, value);
  @$pb.TagNumber(3)
  $core.bool hasTimestampMs() => $_has(2);
  @$pb.TagNumber(3)
  void clearTimestampMs() => $_clearField(3);

  @$pb.TagNumber(4)
  $pb.PbList<$0.TypedKey> get keys => $_getList(3);

  @$pb.TagNumber(5)
  $core.List<$core.int> get content => $_getN(4);
  @$pb.TagNumber(5)
  set content($core.List<$core.int> value) => $_setBytes(4, value);
  @$pb.TagNumber(5)
  $core.bool hasContent() => $_has(4);
  @$pb.TagNumber(5)
  void clearContent() => $_clearField(5);

  @$pb.TagNumber(6)
  $0.SignatureBlock get signature => $_getN(5);
  @$pb.TagNumber(6)
  set signature($0.SignatureBlock value) => $_setField(6, value);
  @$pb.TagNumber(6)
  $core.bool hasSignature() => $_has(5);
  @$pb.TagNumber(6)
  void clearSignature() => $_clearField(6);
  @$pb.TagNumber(6)
  $0.SignatureBlock ensureSignature() => $_ensure(5);
}

class JobAck extends $pb.GeneratedMessage {
  factory JobAck({
    $core.int? jobId,
  }) {
    final result = JobAck._();
    if (jobId != null) result.jobId = jobId;
    return result;
  }

  JobAck._();

  factory JobAck.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      JobAck()..mergeFromBuffer(data, registry);
  factory JobAck.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      JobAck()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'JobAck',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'im.redpanda.proto'),
      createEmptyInstance: JobAck.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'jobId')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  JobAck clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  JobAck copyWith(void Function(JobAck) updates) =>
      super.copyWith((message) => updates(message as JobAck)) as JobAck;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use JobAck() / JobAck.new instead')
  static JobAck create() => JobAck._();
  static $pb.GeneratedMessage $_createMessage() => JobAck._();
  @$core.override
  JobAck createEmptyInstance() => JobAck._();
  @$core.pragma('dart2js:noInline')
  static JobAck getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<JobAck>(JobAck.$_createMessage);
  static JobAck? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get jobId => $_getIZ(0);
  @$pb.TagNumber(1)
  set jobId($core.int value) => $_setSignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasJobId() => $_has(0);
  @$pb.TagNumber(1)
  void clearJobId() => $_clearField(1);
}

class FlaschenpostPut extends $pb.GeneratedMessage {
  factory FlaschenpostPut({
    $core.List<$core.int>? content,
    $core.List<$core.int>? ohId,
    $core.bool? wantResponse,
    $core.int? hopCount,
    $core.List<$core.int>? sessionTag,
    $core.List<$core.int>? returnPath,
  }) {
    final result = FlaschenpostPut._();
    if (content != null) result.content = content;
    if (ohId != null) result.ohId = ohId;
    if (wantResponse != null) result.wantResponse = wantResponse;
    if (hopCount != null) result.hopCount = hopCount;
    if (sessionTag != null) result.sessionTag = sessionTag;
    if (returnPath != null) result.returnPath = returnPath;
    return result;
  }

  FlaschenpostPut._();

  factory FlaschenpostPut.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FlaschenpostPut()..mergeFromBuffer(data, registry);
  factory FlaschenpostPut.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FlaschenpostPut()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FlaschenpostPut',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'im.redpanda.proto'),
      createEmptyInstance: FlaschenpostPut.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'content', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'ohId', $pb.PbFieldType.OY)
    ..aOB(3, _omitFieldNames ? '' : 'wantResponse')
    ..aI(4, _omitFieldNames ? '' : 'hopCount', fieldType: $pb.PbFieldType.OU3)
    ..a<$core.List<$core.int>>(
        5, _omitFieldNames ? '' : 'sessionTag', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        6, _omitFieldNames ? '' : 'returnPath', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FlaschenpostPut clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FlaschenpostPut copyWith(void Function(FlaschenpostPut) updates) =>
      super.copyWith((message) => updates(message as FlaschenpostPut))
          as FlaschenpostPut;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FlaschenpostPut() / FlaschenpostPut.new instead')
  static FlaschenpostPut create() => FlaschenpostPut._();
  static $pb.GeneratedMessage $_createMessage() => FlaschenpostPut._();
  @$core.override
  FlaschenpostPut createEmptyInstance() => FlaschenpostPut._();
  @$core.pragma('dart2js:noInline')
  static FlaschenpostPut getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<FlaschenpostPut>(
          FlaschenpostPut.$_createMessage);
  static FlaschenpostPut? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get content => $_getN(0);
  @$pb.TagNumber(1)
  set content($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasContent() => $_has(0);
  @$pb.TagNumber(1)
  void clearContent() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.List<$core.int> get ohId => $_getN(1);
  @$pb.TagNumber(2)
  set ohId($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasOhId() => $_has(1);
  @$pb.TagNumber(2)
  void clearOhId() => $_clearField(2);

  /// MS02b: if set by a directly connected light client, the node answers with
  /// FlaschenpostPutResponse (command 158). Full nodes never set this.
  @$pb.TagNumber(3)
  $core.bool get wantResponse => $_getBF(2);
  @$pb.TagNumber(3)
  set wantResponse($core.bool value) => $_setBool(2, value);
  @$pb.TagNumber(3)
  $core.bool hasWantResponse() => $_has(2);
  @$pb.TagNumber(3)
  void clearWantResponse() => $_clearField(3);

  /// MS02b: number of node-to-node forwards this packet has taken. Incremented on every
  /// forward; packets at the hop limit are dropped instead of forwarded (loop protection).
  @$pb.TagNumber(4)
  $core.int get hopCount => $_getIZ(3);
  @$pb.TagNumber(4)
  set hopCount($core.int value) => $_setUnsignedInt32(3, value);
  @$pb.TagNumber(4)
  $core.bool hasHopCount() => $_has(3);
  @$pb.TagNumber(4)
  void clearHopCount() => $_clearField(4);

  /// MS05: 16-byte reverse-garlic session tag, preserved when the final garlic hop is not the
  /// OH host and the deliver falls back to this MS02b forwarding. Empty (unset) for direct
  /// deposits and untagged delivers; the host node stores it on the MailItem.
  @$pb.TagNumber(5)
  $core.List<$core.int> get sessionTag => $_getN(4);
  @$pb.TagNumber(5)
  set sessionTag($core.List<$core.int> value) => $_setBytes(4, value);
  @$pb.TagNumber(5)
  $core.bool hasSessionTag() => $_has(4);
  @$pb.TagNumber(5)
  void clearSessionTag() => $_clearField(5);

  /// MS06: serialized return-path block ([20 ack_oh_id][16 ack_session_tag][1 hop_count]
  /// [hop_count x (20 kad_id + 32 enc_pub)]), preserved when a CMD_DELIVER_ACKED deliver falls
  /// back to this MS02b forwarding — the node that makes the final deposit decision builds and
  /// sends the R-ACK (see ReturnPath / RoutingAckSender). Empty (unset) = no R-ACK requested.
  /// With the protocol-24 switch the block is that of ReturnPathV24 instead: [u8 0x02][u16 onion
  /// suite][u64 expires_at, Unix seconds][20 ack_oh_id][16 ack_session_tag][u8 hop_count]
  /// [hop_count x (20 kad_id + key-agreement public key, length of the suite)], big endian. A node
  /// passes it on unchanged.
  @$pb.TagNumber(6)
  $core.List<$core.int> get returnPath => $_getN(5);
  @$pb.TagNumber(6)
  set returnPath($core.List<$core.int> value) => $_setBytes(5, value);
  @$pb.TagNumber(6)
  $core.bool hasReturnPath() => $_has(5);
  @$pb.TagNumber(6)
  void clearReturnPath() => $_clearField(6);
}

enum PandaMessage_Content {
  ping,
  pong,
  requestPeerList,
  sendPeerList,
  kademliaGet,
  kademliaGetAnswer,
  kademliaStore,
  jobAck,
  flaschenpostPut,
  notSet
}

/// Unified envelope for future-proofing or batching,
/// though we currently use a 1-byte header for dispatch.
class PandaMessage extends $pb.GeneratedMessage {
  factory PandaMessage({
    Ping? ping,
    Pong? pong,
    RequestPeerList? requestPeerList,
    SendPeerList? sendPeerList,
    KademliaGet? kademliaGet,
    KademliaGetAnswer? kademliaGetAnswer,
    KademliaStore? kademliaStore,
    JobAck? jobAck,
    FlaschenpostPut? flaschenpostPut,
  }) {
    final result = PandaMessage._();
    if (ping != null) result.ping = ping;
    if (pong != null) result.pong = pong;
    if (requestPeerList != null) result.requestPeerList = requestPeerList;
    if (sendPeerList != null) result.sendPeerList = sendPeerList;
    if (kademliaGet != null) result.kademliaGet = kademliaGet;
    if (kademliaGetAnswer != null) result.kademliaGetAnswer = kademliaGetAnswer;
    if (kademliaStore != null) result.kademliaStore = kademliaStore;
    if (jobAck != null) result.jobAck = jobAck;
    if (flaschenpostPut != null) result.flaschenpostPut = flaschenpostPut;
    return result;
  }

  PandaMessage._();

  factory PandaMessage.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PandaMessage()..mergeFromBuffer(data, registry);
  factory PandaMessage.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PandaMessage()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, PandaMessage_Content>
      _PandaMessage_ContentByTag = {
    1: PandaMessage_Content.ping,
    2: PandaMessage_Content.pong,
    3: PandaMessage_Content.requestPeerList,
    4: PandaMessage_Content.sendPeerList,
    5: PandaMessage_Content.kademliaGet,
    6: PandaMessage_Content.kademliaGetAnswer,
    7: PandaMessage_Content.kademliaStore,
    8: PandaMessage_Content.jobAck,
    9: PandaMessage_Content.flaschenpostPut,
    0: PandaMessage_Content.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PandaMessage',
      package:
          const $pb.PackageName(_omitMessageNames ? '' : 'im.redpanda.proto'),
      createEmptyInstance: PandaMessage.$_createMessage)
    ..oo(0, [1, 2, 3, 4, 5, 6, 7, 8, 9])
    ..aOM<Ping>(1, _omitFieldNames ? '' : 'ping',
        subBuilder: Ping.$_createMessage)
    ..aOM<Pong>(2, _omitFieldNames ? '' : 'pong',
        subBuilder: Pong.$_createMessage)
    ..aOM<RequestPeerList>(3, _omitFieldNames ? '' : 'requestPeerList',
        subBuilder: RequestPeerList.$_createMessage)
    ..aOM<SendPeerList>(4, _omitFieldNames ? '' : 'sendPeerList',
        subBuilder: SendPeerList.$_createMessage)
    ..aOM<KademliaGet>(5, _omitFieldNames ? '' : 'kademliaGet',
        subBuilder: KademliaGet.$_createMessage)
    ..aOM<KademliaGetAnswer>(6, _omitFieldNames ? '' : 'kademliaGetAnswer',
        subBuilder: KademliaGetAnswer.$_createMessage)
    ..aOM<KademliaStore>(7, _omitFieldNames ? '' : 'kademliaStore',
        subBuilder: KademliaStore.$_createMessage)
    ..aOM<JobAck>(8, _omitFieldNames ? '' : 'jobAck',
        subBuilder: JobAck.$_createMessage)
    ..aOM<FlaschenpostPut>(9, _omitFieldNames ? '' : 'flaschenpostPut',
        subBuilder: FlaschenpostPut.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PandaMessage clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PandaMessage copyWith(void Function(PandaMessage) updates) =>
      super.copyWith((message) => updates(message as PandaMessage))
          as PandaMessage;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PandaMessage() / PandaMessage.new instead')
  static PandaMessage create() => PandaMessage._();
  static $pb.GeneratedMessage $_createMessage() => PandaMessage._();
  @$core.override
  PandaMessage createEmptyInstance() => PandaMessage._();
  @$core.pragma('dart2js:noInline')
  static PandaMessage getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PandaMessage>(
          PandaMessage.$_createMessage);
  static PandaMessage? _defaultInstance;

  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  @$pb.TagNumber(3)
  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  @$pb.TagNumber(6)
  @$pb.TagNumber(7)
  @$pb.TagNumber(8)
  @$pb.TagNumber(9)
  PandaMessage_Content whichContent() =>
      _PandaMessage_ContentByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(1)
  @$pb.TagNumber(2)
  @$pb.TagNumber(3)
  @$pb.TagNumber(4)
  @$pb.TagNumber(5)
  @$pb.TagNumber(6)
  @$pb.TagNumber(7)
  @$pb.TagNumber(8)
  @$pb.TagNumber(9)
  void clearContent() => $_clearField($_whichOneof(0));

  @$pb.TagNumber(1)
  Ping get ping => $_getN(0);
  @$pb.TagNumber(1)
  set ping(Ping value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasPing() => $_has(0);
  @$pb.TagNumber(1)
  void clearPing() => $_clearField(1);
  @$pb.TagNumber(1)
  Ping ensurePing() => $_ensure(0);

  @$pb.TagNumber(2)
  Pong get pong => $_getN(1);
  @$pb.TagNumber(2)
  set pong(Pong value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasPong() => $_has(1);
  @$pb.TagNumber(2)
  void clearPong() => $_clearField(2);
  @$pb.TagNumber(2)
  Pong ensurePong() => $_ensure(1);

  @$pb.TagNumber(3)
  RequestPeerList get requestPeerList => $_getN(2);
  @$pb.TagNumber(3)
  set requestPeerList(RequestPeerList value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasRequestPeerList() => $_has(2);
  @$pb.TagNumber(3)
  void clearRequestPeerList() => $_clearField(3);
  @$pb.TagNumber(3)
  RequestPeerList ensureRequestPeerList() => $_ensure(2);

  @$pb.TagNumber(4)
  SendPeerList get sendPeerList => $_getN(3);
  @$pb.TagNumber(4)
  set sendPeerList(SendPeerList value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasSendPeerList() => $_has(3);
  @$pb.TagNumber(4)
  void clearSendPeerList() => $_clearField(4);
  @$pb.TagNumber(4)
  SendPeerList ensureSendPeerList() => $_ensure(3);

  @$pb.TagNumber(5)
  KademliaGet get kademliaGet => $_getN(4);
  @$pb.TagNumber(5)
  set kademliaGet(KademliaGet value) => $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasKademliaGet() => $_has(4);
  @$pb.TagNumber(5)
  void clearKademliaGet() => $_clearField(5);
  @$pb.TagNumber(5)
  KademliaGet ensureKademliaGet() => $_ensure(4);

  @$pb.TagNumber(6)
  KademliaGetAnswer get kademliaGetAnswer => $_getN(5);
  @$pb.TagNumber(6)
  set kademliaGetAnswer(KademliaGetAnswer value) => $_setField(6, value);
  @$pb.TagNumber(6)
  $core.bool hasKademliaGetAnswer() => $_has(5);
  @$pb.TagNumber(6)
  void clearKademliaGetAnswer() => $_clearField(6);
  @$pb.TagNumber(6)
  KademliaGetAnswer ensureKademliaGetAnswer() => $_ensure(5);

  @$pb.TagNumber(7)
  KademliaStore get kademliaStore => $_getN(6);
  @$pb.TagNumber(7)
  set kademliaStore(KademliaStore value) => $_setField(7, value);
  @$pb.TagNumber(7)
  $core.bool hasKademliaStore() => $_has(6);
  @$pb.TagNumber(7)
  void clearKademliaStore() => $_clearField(7);
  @$pb.TagNumber(7)
  KademliaStore ensureKademliaStore() => $_ensure(6);

  @$pb.TagNumber(8)
  JobAck get jobAck => $_getN(7);
  @$pb.TagNumber(8)
  set jobAck(JobAck value) => $_setField(8, value);
  @$pb.TagNumber(8)
  $core.bool hasJobAck() => $_has(7);
  @$pb.TagNumber(8)
  void clearJobAck() => $_clearField(8);
  @$pb.TagNumber(8)
  JobAck ensureJobAck() => $_ensure(7);

  @$pb.TagNumber(9)
  FlaschenpostPut get flaschenpostPut => $_getN(8);
  @$pb.TagNumber(9)
  set flaschenpostPut(FlaschenpostPut value) => $_setField(9, value);
  @$pb.TagNumber(9)
  $core.bool hasFlaschenpostPut() => $_has(8);
  @$pb.TagNumber(9)
  void clearFlaschenpostPut() => $_clearField(9);
  @$pb.TagNumber(9)
  FlaschenpostPut ensureFlaschenpostPut() => $_ensure(8);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
