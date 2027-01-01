// This is a generated file - do not edit.
//
// Generated from client/channel_message.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:fixnum/fixnum.dart' as $fixnum;
import 'package:protobuf/protobuf.dart' as $pb;

import 'channel_message.pbenum.dart';

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

export 'channel_message.pbenum.dart';

/// The inner plaintext of a channel message (MS03 message-format-v2).
/// Field 4 has never been used.
class ChannelMessage extends $pb.GeneratedMessage {
  factory ChannelMessage({
    $core.List<$core.int>? messageId,
    $fixnum.Int64? timestampMs,
    $core.String? content,
    $core.List<$core.int>? replyPath,
    $core.List<$core.int>? ackMessageId,
    $core.List<$core.int>? groupHandshake,
    $core.List<$core.int>? groupControl,
    $core.List<$core.int>? ohUpdate,
    $core.List<$core.int>? pairingCommit,
    $core.List<$core.int>? pairingNonce,
    Picture? picture,
    PictureReport? pictureReport,
    $core.String? senderName,
    Sign? sign,
    $core.List<$core.int>? replyTo,
    Reaction? reaction,
    $core.List<$core.int>? ackMailbox,
  }) {
    final result = ChannelMessage._();
    if (messageId != null) result.messageId = messageId;
    if (timestampMs != null) result.timestampMs = timestampMs;
    if (content != null) result.content = content;
    if (replyPath != null) result.replyPath = replyPath;
    if (ackMessageId != null) result.ackMessageId = ackMessageId;
    if (groupHandshake != null) result.groupHandshake = groupHandshake;
    if (groupControl != null) result.groupControl = groupControl;
    if (ohUpdate != null) result.ohUpdate = ohUpdate;
    if (pairingCommit != null) result.pairingCommit = pairingCommit;
    if (pairingNonce != null) result.pairingNonce = pairingNonce;
    if (picture != null) result.picture = picture;
    if (pictureReport != null) result.pictureReport = pictureReport;
    if (senderName != null) result.senderName = senderName;
    if (sign != null) result.sign = sign;
    if (replyTo != null) result.replyTo = replyTo;
    if (reaction != null) result.reaction = reaction;
    if (ackMailbox != null) result.ackMailbox = ackMailbox;
    return result;
  }

  ChannelMessage._();

  factory ChannelMessage.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ChannelMessage()..mergeFromBuffer(data, registry);
  factory ChannelMessage.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ChannelMessage()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ChannelMessage',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.client.v1'),
      createEmptyInstance: ChannelMessage.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'messageId', $pb.PbFieldType.OY)
    ..aInt64(2, _omitFieldNames ? '' : 'timestampMs')
    ..aOS(3, _omitFieldNames ? '' : 'content')
    ..a<$core.List<$core.int>>(
        5, _omitFieldNames ? '' : 'replyPath', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        6, _omitFieldNames ? '' : 'ackMessageId', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        7, _omitFieldNames ? '' : 'groupHandshake', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        8, _omitFieldNames ? '' : 'groupControl', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        9, _omitFieldNames ? '' : 'ohUpdate', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        10, _omitFieldNames ? '' : 'pairingCommit', $pb.PbFieldType.OY)
    ..a<$core.List<$core.int>>(
        11, _omitFieldNames ? '' : 'pairingNonce', $pb.PbFieldType.OY)
    ..aOM<Picture>(12, _omitFieldNames ? '' : 'picture',
        subBuilder: Picture.$_createMessage)
    ..aOM<PictureReport>(13, _omitFieldNames ? '' : 'pictureReport',
        subBuilder: PictureReport.$_createMessage)
    ..aOS(14, _omitFieldNames ? '' : 'senderName')
    ..aOM<Sign>(15, _omitFieldNames ? '' : 'sign',
        subBuilder: Sign.$_createMessage)
    ..a<$core.List<$core.int>>(
        16, _omitFieldNames ? '' : 'replyTo', $pb.PbFieldType.OY)
    ..aOM<Reaction>(17, _omitFieldNames ? '' : 'reaction',
        subBuilder: Reaction.$_createMessage)
    ..a<$core.List<$core.int>>(
        18, _omitFieldNames ? '' : 'ackMailbox', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ChannelMessage clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ChannelMessage copyWith(void Function(ChannelMessage) updates) =>
      super.copyWith((message) => updates(message as ChannelMessage))
          as ChannelMessage;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ChannelMessage() / ChannelMessage.new instead')
  static ChannelMessage create() => ChannelMessage._();
  static $pb.GeneratedMessage $_createMessage() => ChannelMessage._();
  @$core.override
  ChannelMessage createEmptyInstance() => ChannelMessage._();
  @$core.pragma('dart2js:noInline')
  static ChannelMessage getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ChannelMessage>(
          ChannelMessage.$_createMessage);
  static ChannelMessage? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get messageId => $_getN(0);
  @$pb.TagNumber(1)
  set messageId($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMessageId() => $_has(0);
  @$pb.TagNumber(1)
  void clearMessageId() => $_clearField(1);

  @$pb.TagNumber(2)
  $fixnum.Int64 get timestampMs => $_getI64(1);
  @$pb.TagNumber(2)
  set timestampMs($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasTimestampMs() => $_has(1);
  @$pb.TagNumber(2)
  void clearTimestampMs() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.String get content => $_getSZ(2);
  @$pb.TagNumber(3)
  set content($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasContent() => $_has(2);
  @$pb.TagNumber(3)
  void clearContent() => $_clearField(3);

  @$pb.TagNumber(5)
  $core.List<$core.int> get replyPath => $_getN(3);
  @$pb.TagNumber(5)
  set replyPath($core.List<$core.int> value) => $_setBytes(3, value);
  @$pb.TagNumber(5)
  $core.bool hasReplyPath() => $_has(3);
  @$pb.TagNumber(5)
  void clearReplyPath() => $_clearField(5);

  @$pb.TagNumber(6)
  $core.List<$core.int> get ackMessageId => $_getN(4);
  @$pb.TagNumber(6)
  set ackMessageId($core.List<$core.int> value) => $_setBytes(4, value);
  @$pb.TagNumber(6)
  $core.bool hasAckMessageId() => $_has(4);
  @$pb.TagNumber(6)
  void clearAckMessageId() => $_clearField(6);

  @$pb.TagNumber(7)
  $core.List<$core.int> get groupHandshake => $_getN(5);
  @$pb.TagNumber(7)
  set groupHandshake($core.List<$core.int> value) => $_setBytes(5, value);
  @$pb.TagNumber(7)
  $core.bool hasGroupHandshake() => $_has(5);
  @$pb.TagNumber(7)
  void clearGroupHandshake() => $_clearField(7);

  @$pb.TagNumber(8)
  $core.List<$core.int> get groupControl => $_getN(6);
  @$pb.TagNumber(8)
  set groupControl($core.List<$core.int> value) => $_setBytes(6, value);
  @$pb.TagNumber(8)
  $core.bool hasGroupControl() => $_has(6);
  @$pb.TagNumber(8)
  void clearGroupControl() => $_clearField(8);

  @$pb.TagNumber(9)
  $core.List<$core.int> get ohUpdate => $_getN(7);
  @$pb.TagNumber(9)
  set ohUpdate($core.List<$core.int> value) => $_setBytes(7, value);
  @$pb.TagNumber(9)
  $core.bool hasOhUpdate() => $_has(7);
  @$pb.TagNumber(9)
  void clearOhUpdate() => $_clearField(9);

  /// Comparing words after pairing; at most one of the two is set, 32 bytes.
  @$pb.TagNumber(10)
  $core.List<$core.int> get pairingCommit => $_getN(8);
  @$pb.TagNumber(10)
  set pairingCommit($core.List<$core.int> value) => $_setBytes(8, value);
  @$pb.TagNumber(10)
  $core.bool hasPairingCommit() => $_has(8);
  @$pb.TagNumber(10)
  void clearPairingCommit() => $_clearField(10);

  @$pb.TagNumber(11)
  $core.List<$core.int> get pairingNonce => $_getN(9);
  @$pb.TagNumber(11)
  set pairingNonce($core.List<$core.int> value) => $_setBytes(9, value);
  @$pb.TagNumber(11)
  $core.bool hasPairingNonce() => $_has(9);
  @$pb.TagNumber(11)
  void clearPairingNonce() => $_clearField(11);

  @$pb.TagNumber(12)
  Picture get picture => $_getN(10);
  @$pb.TagNumber(12)
  set picture(Picture value) => $_setField(12, value);
  @$pb.TagNumber(12)
  $core.bool hasPicture() => $_has(10);
  @$pb.TagNumber(12)
  void clearPicture() => $_clearField(12);
  @$pb.TagNumber(12)
  Picture ensurePicture() => $_ensure(10);

  @$pb.TagNumber(13)
  PictureReport get pictureReport => $_getN(11);
  @$pb.TagNumber(13)
  set pictureReport(PictureReport value) => $_setField(13, value);
  @$pb.TagNumber(13)
  $core.bool hasPictureReport() => $_has(11);
  @$pb.TagNumber(13)
  void clearPictureReport() => $_clearField(13);
  @$pb.TagNumber(13)
  PictureReport ensurePictureReport() => $_ensure(11);

  /// The name the sender goes by (1:1 only). Never under the keys of the code
  /// itself: whoever has seen the code could read it.
  @$pb.TagNumber(14)
  $core.String get senderName => $_getSZ(12);
  @$pb.TagNumber(14)
  set senderName($core.String value) => $_setString(12, value);
  @$pb.TagNumber(14)
  $core.bool hasSenderName() => $_has(12);
  @$pb.TagNumber(14)
  void clearSenderName() => $_clearField(14);

  /// Never a chat message, never acknowledged (1:1 only). ack_message_id is
  /// then the own message_id, so that an app without this field shows nothing.
  @$pb.TagNumber(15)
  Sign get sign => $_getN(13);
  @$pb.TagNumber(15)
  set sign(Sign value) => $_setField(15, value);
  @$pb.TagNumber(15)
  $core.bool hasSign() => $_has(13);
  @$pb.TagNumber(15)
  void clearSign() => $_clearField(15);
  @$pb.TagNumber(15)
  Sign ensureSign() => $_ensure(13);

  @$pb.TagNumber(16)
  $core.List<$core.int> get replyTo => $_getN(14);
  @$pb.TagNumber(16)
  set replyTo($core.List<$core.int> value) => $_setBytes(14, value);
  @$pb.TagNumber(16)
  $core.bool hasReplyTo() => $_has(14);
  @$pb.TagNumber(16)
  void clearReplyTo() => $_clearField(16);

  /// Never a chat message, but acknowledged like one; content is then ignored.
  @$pb.TagNumber(17)
  Reaction get reaction => $_getN(15);
  @$pb.TagNumber(17)
  set reaction(Reaction value) => $_setField(17, value);
  @$pb.TagNumber(17)
  $core.bool hasReaction() => $_has(15);
  @$pb.TagNumber(17)
  void clearReaction() => $_clearField(17);
  @$pb.TagNumber(17)
  Reaction ensureReaction() => $_ensure(15);

  /// With ack_message_id only (1:1 only): the mailbox of the one who confirms
  /// from which the message was first read, its oh_id, 20 bytes. Only one the
  /// other side was told of; nothing else about the way is ever said.
  @$pb.TagNumber(18)
  $core.List<$core.int> get ackMailbox => $_getN(16);
  @$pb.TagNumber(18)
  set ackMailbox($core.List<$core.int> value) => $_setBytes(16, value);
  @$pb.TagNumber(18)
  $core.bool hasAckMailbox() => $_has(16);
  @$pb.TagNumber(18)
  void clearAckMailbox() => $_clearField(18);
}

/// What somebody says to one message. The newest of a person counts, by
/// timestamp_ms and then message_id.
class Reaction extends $pb.GeneratedMessage {
  factory Reaction({
    $core.List<$core.int>? target,
    Reaction_Kind? kind,
  }) {
    final result = Reaction._();
    if (target != null) result.target = target;
    if (kind != null) result.kind = kind;
    return result;
  }

  Reaction._();

  factory Reaction.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Reaction()..mergeFromBuffer(data, registry);
  factory Reaction.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Reaction()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Reaction',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.client.v1'),
      createEmptyInstance: Reaction.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'target', $pb.PbFieldType.OY)
    ..aE<Reaction_Kind>(2, _omitFieldNames ? '' : 'kind',
        enumValues: Reaction_Kind.values)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Reaction clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Reaction copyWith(void Function(Reaction) updates) =>
      super.copyWith((message) => updates(message as Reaction)) as Reaction;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Reaction() / Reaction.new instead')
  static Reaction create() => Reaction._();
  static $pb.GeneratedMessage $_createMessage() => Reaction._();
  @$core.override
  Reaction createEmptyInstance() => Reaction._();
  @$core.pragma('dart2js:noInline')
  static Reaction getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Reaction>(Reaction.$_createMessage);
  static Reaction? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get target => $_getN(0);
  @$pb.TagNumber(1)
  set target($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasTarget() => $_has(0);
  @$pb.TagNumber(1)
  void clearTarget() => $_clearField(1);

  @$pb.TagNumber(2)
  Reaction_Kind get kind => $_getN(1);
  @$pb.TagNumber(2)
  set kind(Reaction_Kind value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasKind() => $_has(1);
  @$pb.TagNumber(2)
  void clearKind() => $_clearField(2);
}

enum Picture_Place { mailbox, notSet }

/// What a picture is, apart from where its bytes lie.
class Picture extends $pb.GeneratedMessage {
  factory Picture({
    $core.int? version,
    $core.List<$core.int>? key,
    $core.int? size,
    $core.List<$core.int>? sha256,
    MailboxPieces? mailbox,
  }) {
    final result = Picture._();
    if (version != null) result.version = version;
    if (key != null) result.key = key;
    if (size != null) result.size = size;
    if (sha256 != null) result.sha256 = sha256;
    if (mailbox != null) result.mailbox = mailbox;
    return result;
  }

  Picture._();

  factory Picture.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Picture()..mergeFromBuffer(data, registry);
  factory Picture.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Picture()..mergeFromJson(json, registry);

  static const $core.Map<$core.int, Picture_Place> _Picture_PlaceByTag = {
    5: Picture_Place.mailbox,
    0: Picture_Place.notSet
  };
  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Picture',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.client.v1'),
      createEmptyInstance: Picture.$_createMessage)
    ..oo(0, [5])
    ..aI(1, _omitFieldNames ? '' : 'version', fieldType: $pb.PbFieldType.OU3)
    ..a<$core.List<$core.int>>(
        2, _omitFieldNames ? '' : 'key', $pb.PbFieldType.OY)
    ..aI(3, _omitFieldNames ? '' : 'size', fieldType: $pb.PbFieldType.OU3)
    ..a<$core.List<$core.int>>(
        4, _omitFieldNames ? '' : 'sha256', $pb.PbFieldType.OY)
    ..aOM<MailboxPieces>(5, _omitFieldNames ? '' : 'mailbox',
        subBuilder: MailboxPieces.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Picture clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Picture copyWith(void Function(Picture) updates) =>
      super.copyWith((message) => updates(message as Picture)) as Picture;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Picture() / Picture.new instead')
  static Picture create() => Picture._();
  static $pb.GeneratedMessage $_createMessage() => Picture._();
  @$core.override
  Picture createEmptyInstance() => Picture._();
  @$core.pragma('dart2js:noInline')
  static Picture getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Picture>(Picture.$_createMessage);
  static Picture? _defaultInstance;

  @$pb.TagNumber(5)
  Picture_Place whichPlace() => _Picture_PlaceByTag[$_whichOneof(0)]!;
  @$pb.TagNumber(5)
  void clearPlace() => $_clearField($_whichOneof(0));

  @$pb.TagNumber(1)
  $core.int get version => $_getIZ(0);
  @$pb.TagNumber(1)
  set version($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasVersion() => $_has(0);
  @$pb.TagNumber(1)
  void clearVersion() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.List<$core.int> get key => $_getN(1);
  @$pb.TagNumber(2)
  set key($core.List<$core.int> value) => $_setBytes(1, value);
  @$pb.TagNumber(2)
  $core.bool hasKey() => $_has(1);
  @$pb.TagNumber(2)
  void clearKey() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get size => $_getIZ(2);
  @$pb.TagNumber(3)
  set size($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSize() => $_has(2);
  @$pb.TagNumber(3)
  void clearSize() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.List<$core.int> get sha256 => $_getN(3);
  @$pb.TagNumber(4)
  set sha256($core.List<$core.int> value) => $_setBytes(3, value);
  @$pb.TagNumber(4)
  $core.bool hasSha256() => $_has(3);
  @$pb.TagNumber(4)
  void clearSha256() => $_clearField(4);

  @$pb.TagNumber(5)
  MailboxPieces get mailbox => $_getN(4);
  @$pb.TagNumber(5)
  set mailbox(MailboxPieces value) => $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasMailbox() => $_has(4);
  @$pb.TagNumber(5)
  void clearMailbox() => $_clearField(5);
  @$pb.TagNumber(5)
  MailboxPieces ensureMailbox() => $_ensure(4);
}

/// The picture lies in the mailboxes of the receiver, in pieces of its own:
///   [0x07][id 16][nonce 12][AES-GCM(index 2 BE + bytes) + tag 16]
class MailboxPieces extends $pb.GeneratedMessage {
  factory MailboxPieces({
    $core.List<$core.int>? id,
    $core.int? count,
    $core.int? pieceSize,
  }) {
    final result = MailboxPieces._();
    if (id != null) result.id = id;
    if (count != null) result.count = count;
    if (pieceSize != null) result.pieceSize = pieceSize;
    return result;
  }

  MailboxPieces._();

  factory MailboxPieces.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MailboxPieces()..mergeFromBuffer(data, registry);
  factory MailboxPieces.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      MailboxPieces()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'MailboxPieces',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.client.v1'),
      createEmptyInstance: MailboxPieces.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'id', $pb.PbFieldType.OY)
    ..aI(2, _omitFieldNames ? '' : 'count', fieldType: $pb.PbFieldType.OU3)
    ..aI(3, _omitFieldNames ? '' : 'pieceSize', fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MailboxPieces clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  MailboxPieces copyWith(void Function(MailboxPieces) updates) =>
      super.copyWith((message) => updates(message as MailboxPieces))
          as MailboxPieces;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use MailboxPieces() / MailboxPieces.new instead')
  static MailboxPieces create() => MailboxPieces._();
  static $pb.GeneratedMessage $_createMessage() => MailboxPieces._();
  @$core.override
  MailboxPieces createEmptyInstance() => MailboxPieces._();
  @$core.pragma('dart2js:noInline')
  static MailboxPieces getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<MailboxPieces>(
          MailboxPieces.$_createMessage);
  static MailboxPieces? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get id => $_getN(0);
  @$pb.TagNumber(1)
  set id($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get count => $_getIZ(1);
  @$pb.TagNumber(2)
  set count($core.int value) => $_setUnsignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasCount() => $_has(1);
  @$pb.TagNumber(2)
  void clearCount() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get pieceSize => $_getIZ(2);
  @$pb.TagNumber(3)
  set pieceSize($core.int value) => $_setUnsignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasPieceSize() => $_has(2);
  @$pb.TagNumber(3)
  void clearPieceSize() => $_clearField(3);
}

/// From the receiver: how its open pictures of this chat stand.
class PictureReport extends $pb.GeneratedMessage {
  factory PictureReport({
    $core.int? version,
    $core.Iterable<PictureState>? pictures,
  }) {
    final result = PictureReport._();
    if (version != null) result.version = version;
    if (pictures != null) result.pictures.addAll(pictures);
    return result;
  }

  PictureReport._();

  factory PictureReport.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PictureReport()..mergeFromBuffer(data, registry);
  factory PictureReport.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PictureReport()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PictureReport',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.client.v1'),
      createEmptyInstance: PictureReport.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'version', fieldType: $pb.PbFieldType.OU3)
    ..pPM<PictureState>(2, _omitFieldNames ? '' : 'pictures',
        subBuilder: PictureState.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PictureReport clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PictureReport copyWith(void Function(PictureReport) updates) =>
      super.copyWith((message) => updates(message as PictureReport))
          as PictureReport;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PictureReport() / PictureReport.new instead')
  static PictureReport create() => PictureReport._();
  static $pb.GeneratedMessage $_createMessage() => PictureReport._();
  @$core.override
  PictureReport createEmptyInstance() => PictureReport._();
  @$core.pragma('dart2js:noInline')
  static PictureReport getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PictureReport>(
          PictureReport.$_createMessage);
  static PictureReport? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get version => $_getIZ(0);
  @$pb.TagNumber(1)
  set version($core.int value) => $_setUnsignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasVersion() => $_has(0);
  @$pb.TagNumber(1)
  void clearVersion() => $_clearField(1);

  @$pb.TagNumber(2)
  $pb.PbList<PictureState> get pictures => $_getList(1);
}

class PictureState extends $pb.GeneratedMessage {
  factory PictureState({
    $core.List<$core.int>? id,
    PictureState_State? state,
    $core.List<$core.int>? missing,
  }) {
    final result = PictureState._();
    if (id != null) result.id = id;
    if (state != null) result.state = state;
    if (missing != null) result.missing = missing;
    return result;
  }

  PictureState._();

  factory PictureState.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PictureState()..mergeFromBuffer(data, registry);
  factory PictureState.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      PictureState()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'PictureState',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.client.v1'),
      createEmptyInstance: PictureState.$_createMessage)
    ..a<$core.List<$core.int>>(
        1, _omitFieldNames ? '' : 'id', $pb.PbFieldType.OY)
    ..aE<PictureState_State>(2, _omitFieldNames ? '' : 'state',
        enumValues: PictureState_State.values)
    ..a<$core.List<$core.int>>(
        3, _omitFieldNames ? '' : 'missing', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PictureState clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  PictureState copyWith(void Function(PictureState) updates) =>
      super.copyWith((message) => updates(message as PictureState))
          as PictureState;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use PictureState() / PictureState.new instead')
  static PictureState create() => PictureState._();
  static $pb.GeneratedMessage $_createMessage() => PictureState._();
  @$core.override
  PictureState createEmptyInstance() => PictureState._();
  @$core.pragma('dart2js:noInline')
  static PictureState getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<PictureState>(
          PictureState.$_createMessage);
  static PictureState? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<$core.int> get id => $_getN(0);
  @$pb.TagNumber(1)
  set id($core.List<$core.int> value) => $_setBytes(0, value);
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => $_clearField(1);

  @$pb.TagNumber(2)
  PictureState_State get state => $_getN(1);
  @$pb.TagNumber(2)
  set state(PictureState_State value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasState() => $_has(1);
  @$pb.TagNumber(2)
  void clearState() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.List<$core.int> get missing => $_getN(2);
  @$pb.TagNumber(3)
  set missing($core.List<$core.int> value) => $_setBytes(2, value);
  @$pb.TagNumber(3)
  $core.bool hasMissing() => $_has(2);
  @$pb.TagNumber(3)
  void clearMissing() => $_clearField(3);
}

/// A sign between two contacts: whether the app is on screen, what was read.
class Sign extends $pb.GeneratedMessage {
  factory Sign({
    Sign_Presence? presence,
    $core.bool? ask,
    $core.List<$core.int>? lastSeen,
    $core.Iterable<$core.List<$core.int>>? read,
    $core.List<$core.int>? pad,
  }) {
    final result = Sign._();
    if (presence != null) result.presence = presence;
    if (ask != null) result.ask = ask;
    if (lastSeen != null) result.lastSeen = lastSeen;
    if (read != null) result.read.addAll(read);
    if (pad != null) result.pad = pad;
    return result;
  }

  Sign._();

  factory Sign.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Sign()..mergeFromBuffer(data, registry);
  factory Sign.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      Sign()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'Sign',
      package: const $pb.PackageName(
          _omitMessageNames ? '' : 'im.redpanda.client.v1'),
      createEmptyInstance: Sign.$_createMessage)
    ..aE<Sign_Presence>(1, _omitFieldNames ? '' : 'presence',
        enumValues: Sign_Presence.values)
    ..aOB(2, _omitFieldNames ? '' : 'ask')
    ..a<$core.List<$core.int>>(
        3, _omitFieldNames ? '' : 'lastSeen', $pb.PbFieldType.OY)
    ..p<$core.List<$core.int>>(
        4, _omitFieldNames ? '' : 'read', $pb.PbFieldType.PY)
    ..a<$core.List<$core.int>>(
        5, _omitFieldNames ? '' : 'pad', $pb.PbFieldType.OY)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Sign clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  Sign copyWith(void Function(Sign) updates) =>
      super.copyWith((message) => updates(message as Sign)) as Sign;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use Sign() / Sign.new instead')
  static Sign create() => Sign._();
  static $pb.GeneratedMessage $_createMessage() => Sign._();
  @$core.override
  Sign createEmptyInstance() => Sign._();
  @$core.pragma('dart2js:noInline')
  static Sign getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<Sign>(Sign.$_createMessage);
  static Sign? _defaultInstance;

  @$pb.TagNumber(1)
  Sign_Presence get presence => $_getN(0);
  @$pb.TagNumber(1)
  set presence(Sign_Presence value) => $_setField(1, value);
  @$pb.TagNumber(1)
  $core.bool hasPresence() => $_has(0);
  @$pb.TagNumber(1)
  void clearPresence() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.bool get ask => $_getBF(1);
  @$pb.TagNumber(2)
  set ask($core.bool value) => $_setBool(1, value);
  @$pb.TagNumber(2)
  $core.bool hasAsk() => $_has(1);
  @$pb.TagNumber(2)
  void clearAsk() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.List<$core.int> get lastSeen => $_getN(2);
  @$pb.TagNumber(3)
  set lastSeen($core.List<$core.int> value) => $_setBytes(2, value);
  @$pb.TagNumber(3)
  $core.bool hasLastSeen() => $_has(2);
  @$pb.TagNumber(3)
  void clearLastSeen() => $_clearField(3);

  @$pb.TagNumber(4)
  $pb.PbList<$core.List<$core.int>> get read => $_getList(3);

  @$pb.TagNumber(5)
  $core.List<$core.int> get pad => $_getN(4);
  @$pb.TagNumber(5)
  set pad($core.List<$core.int> value) => $_setBytes(4, value);
  @$pb.TagNumber(5)
  $core.bool hasPad() => $_has(4);
  @$pb.TagNumber(5)
  void clearPad() => $_clearField(5);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
