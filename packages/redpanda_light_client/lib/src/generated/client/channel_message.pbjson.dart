// This is a generated file - do not edit.
//
// Generated from client/channel_message.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports
// ignore_for_file: unused_import

import 'dart:convert' as $convert;
import 'dart:core' as $core;
import 'dart:typed_data' as $typed_data;

@$core.Deprecated('Use channelMessageDescriptor instead')
const ChannelMessage$json = {
  '1': 'ChannelMessage',
  '2': [
    {'1': 'message_id', '3': 1, '4': 1, '5': 12, '10': 'messageId'},
    {'1': 'timestamp_ms', '3': 2, '4': 1, '5': 3, '10': 'timestampMs'},
    {'1': 'content', '3': 3, '4': 1, '5': 9, '10': 'content'},
    {'1': 'reply_path', '3': 5, '4': 1, '5': 12, '10': 'replyPath'},
    {'1': 'ack_message_id', '3': 6, '4': 1, '5': 12, '10': 'ackMessageId'},
    {'1': 'group_handshake', '3': 7, '4': 1, '5': 12, '10': 'groupHandshake'},
    {'1': 'group_control', '3': 8, '4': 1, '5': 12, '10': 'groupControl'},
    {'1': 'oh_update', '3': 9, '4': 1, '5': 12, '10': 'ohUpdate'},
    {'1': 'pairing_commit', '3': 10, '4': 1, '5': 12, '10': 'pairingCommit'},
    {'1': 'pairing_nonce', '3': 11, '4': 1, '5': 12, '10': 'pairingNonce'},
    {
      '1': 'picture',
      '3': 12,
      '4': 1,
      '5': 11,
      '6': '.im.redpanda.client.v1.Picture',
      '10': 'picture'
    },
    {
      '1': 'picture_report',
      '3': 13,
      '4': 1,
      '5': 11,
      '6': '.im.redpanda.client.v1.PictureReport',
      '10': 'pictureReport'
    },
    {'1': 'sender_name', '3': 14, '4': 1, '5': 9, '10': 'senderName'},
    {
      '1': 'sign',
      '3': 15,
      '4': 1,
      '5': 11,
      '6': '.im.redpanda.client.v1.Sign',
      '10': 'sign'
    },
    {'1': 'reply_to', '3': 16, '4': 1, '5': 12, '10': 'replyTo'},
    {
      '1': 'reaction',
      '3': 17,
      '4': 1,
      '5': 11,
      '6': '.im.redpanda.client.v1.Reaction',
      '10': 'reaction'
    },
    {'1': 'ack_mailbox', '3': 18, '4': 1, '5': 12, '10': 'ackMailbox'},
  ],
};

/// Descriptor for `ChannelMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List channelMessageDescriptor = $convert.base64Decode(
    'Cg5DaGFubmVsTWVzc2FnZRIdCgptZXNzYWdlX2lkGAEgASgMUgltZXNzYWdlSWQSIQoMdGltZX'
    'N0YW1wX21zGAIgASgDUgt0aW1lc3RhbXBNcxIYCgdjb250ZW50GAMgASgJUgdjb250ZW50Eh0K'
    'CnJlcGx5X3BhdGgYBSABKAxSCXJlcGx5UGF0aBIkCg5hY2tfbWVzc2FnZV9pZBgGIAEoDFIMYW'
    'NrTWVzc2FnZUlkEicKD2dyb3VwX2hhbmRzaGFrZRgHIAEoDFIOZ3JvdXBIYW5kc2hha2USIwoN'
    'Z3JvdXBfY29udHJvbBgIIAEoDFIMZ3JvdXBDb250cm9sEhsKCW9oX3VwZGF0ZRgJIAEoDFIIb2'
    'hVcGRhdGUSJQoOcGFpcmluZ19jb21taXQYCiABKAxSDXBhaXJpbmdDb21taXQSIwoNcGFpcmlu'
    'Z19ub25jZRgLIAEoDFIMcGFpcmluZ05vbmNlEjgKB3BpY3R1cmUYDCABKAsyHi5pbS5yZWRwYW'
    '5kYS5jbGllbnQudjEuUGljdHVyZVIHcGljdHVyZRJLCg5waWN0dXJlX3JlcG9ydBgNIAEoCzIk'
    'LmltLnJlZHBhbmRhLmNsaWVudC52MS5QaWN0dXJlUmVwb3J0Ug1waWN0dXJlUmVwb3J0Eh8KC3'
    'NlbmRlcl9uYW1lGA4gASgJUgpzZW5kZXJOYW1lEi8KBHNpZ24YDyABKAsyGy5pbS5yZWRwYW5k'
    'YS5jbGllbnQudjEuU2lnblIEc2lnbhIZCghyZXBseV90bxgQIAEoDFIHcmVwbHlUbxI7CghyZW'
    'FjdGlvbhgRIAEoCzIfLmltLnJlZHBhbmRhLmNsaWVudC52MS5SZWFjdGlvblIIcmVhY3Rpb24S'
    'HwoLYWNrX21haWxib3gYEiABKAxSCmFja01haWxib3g=');

@$core.Deprecated('Use reactionDescriptor instead')
const Reaction$json = {
  '1': 'Reaction',
  '2': [
    {'1': 'target', '3': 1, '4': 1, '5': 12, '10': 'target'},
    {
      '1': 'kind',
      '3': 2,
      '4': 1,
      '5': 14,
      '6': '.im.redpanda.client.v1.Reaction.Kind',
      '10': 'kind'
    },
  ],
  '4': [Reaction_Kind$json],
};

@$core.Deprecated('Use reactionDescriptor instead')
const Reaction_Kind$json = {
  '1': 'Kind',
  '2': [
    {'1': 'UNSPECIFIED', '2': 0},
    {'1': 'NONE', '2': 1},
    {'1': 'THUMBS_UP', '2': 2},
    {'1': 'HEART', '2': 3},
    {'1': 'LAUGH', '2': 4},
    {'1': 'SURPRISED', '2': 5},
    {'1': 'SAD', '2': 6},
    {'1': 'THANKS', '2': 7},
  ],
};

/// Descriptor for `Reaction`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List reactionDescriptor = $convert.base64Decode(
    'CghSZWFjdGlvbhIWCgZ0YXJnZXQYASABKAxSBnRhcmdldBI4CgRraW5kGAIgASgOMiQuaW0ucm'
    'VkcGFuZGEuY2xpZW50LnYxLlJlYWN0aW9uLktpbmRSBGtpbmQiagoES2luZBIPCgtVTlNQRUNJ'
    'RklFRBAAEggKBE5PTkUQARINCglUSFVNQlNfVVAQAhIJCgVIRUFSVBADEgkKBUxBVUdIEAQSDQ'
    'oJU1VSUFJJU0VEEAUSBwoDU0FEEAYSCgoGVEhBTktTEAc=');

@$core.Deprecated('Use pictureDescriptor instead')
const Picture$json = {
  '1': 'Picture',
  '2': [
    {'1': 'version', '3': 1, '4': 1, '5': 13, '10': 'version'},
    {'1': 'key', '3': 2, '4': 1, '5': 12, '10': 'key'},
    {'1': 'size', '3': 3, '4': 1, '5': 13, '10': 'size'},
    {'1': 'sha256', '3': 4, '4': 1, '5': 12, '10': 'sha256'},
    {
      '1': 'mailbox',
      '3': 5,
      '4': 1,
      '5': 11,
      '6': '.im.redpanda.client.v1.MailboxPieces',
      '9': 0,
      '10': 'mailbox'
    },
  ],
  '8': [
    {'1': 'place'},
  ],
};

/// Descriptor for `Picture`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List pictureDescriptor = $convert.base64Decode(
    'CgdQaWN0dXJlEhgKB3ZlcnNpb24YASABKA1SB3ZlcnNpb24SEAoDa2V5GAIgASgMUgNrZXkSEg'
    'oEc2l6ZRgDIAEoDVIEc2l6ZRIWCgZzaGEyNTYYBCABKAxSBnNoYTI1NhJACgdtYWlsYm94GAUg'
    'ASgLMiQuaW0ucmVkcGFuZGEuY2xpZW50LnYxLk1haWxib3hQaWVjZXNIAFIHbWFpbGJveEIHCg'
    'VwbGFjZQ==');

@$core.Deprecated('Use mailboxPiecesDescriptor instead')
const MailboxPieces$json = {
  '1': 'MailboxPieces',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 12, '10': 'id'},
    {'1': 'count', '3': 2, '4': 1, '5': 13, '10': 'count'},
    {'1': 'piece_size', '3': 3, '4': 1, '5': 13, '10': 'pieceSize'},
  ],
};

/// Descriptor for `MailboxPieces`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List mailboxPiecesDescriptor = $convert.base64Decode(
    'Cg1NYWlsYm94UGllY2VzEg4KAmlkGAEgASgMUgJpZBIUCgVjb3VudBgCIAEoDVIFY291bnQSHQ'
    'oKcGllY2Vfc2l6ZRgDIAEoDVIJcGllY2VTaXpl');

@$core.Deprecated('Use pictureReportDescriptor instead')
const PictureReport$json = {
  '1': 'PictureReport',
  '2': [
    {'1': 'version', '3': 1, '4': 1, '5': 13, '10': 'version'},
    {
      '1': 'pictures',
      '3': 2,
      '4': 3,
      '5': 11,
      '6': '.im.redpanda.client.v1.PictureState',
      '10': 'pictures'
    },
  ],
};

/// Descriptor for `PictureReport`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List pictureReportDescriptor = $convert.base64Decode(
    'Cg1QaWN0dXJlUmVwb3J0EhgKB3ZlcnNpb24YASABKA1SB3ZlcnNpb24SPwoIcGljdHVyZXMYAi'
    'ADKAsyIy5pbS5yZWRwYW5kYS5jbGllbnQudjEuUGljdHVyZVN0YXRlUghwaWN0dXJlcw==');

@$core.Deprecated('Use pictureStateDescriptor instead')
const PictureState$json = {
  '1': 'PictureState',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 12, '10': 'id'},
    {
      '1': 'state',
      '3': 2,
      '4': 1,
      '5': 14,
      '6': '.im.redpanda.client.v1.PictureState.State',
      '10': 'state'
    },
    {'1': 'missing', '3': 3, '4': 1, '5': 12, '10': 'missing'},
  ],
  '4': [PictureState_State$json],
};

@$core.Deprecated('Use pictureStateDescriptor instead')
const PictureState_State$json = {
  '1': 'State',
  '2': [
    {'1': 'UNSPECIFIED', '2': 0},
    {'1': 'MISSING', '2': 1},
    {'1': 'COMPLETE', '2': 2},
    {'1': 'REFUSED', '2': 3},
  ],
};

/// Descriptor for `PictureState`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List pictureStateDescriptor = $convert.base64Decode(
    'CgxQaWN0dXJlU3RhdGUSDgoCaWQYASABKAxSAmlkEj8KBXN0YXRlGAIgASgOMikuaW0ucmVkcG'
    'FuZGEuY2xpZW50LnYxLlBpY3R1cmVTdGF0ZS5TdGF0ZVIFc3RhdGUSGAoHbWlzc2luZxgDIAEo'
    'DFIHbWlzc2luZyJACgVTdGF0ZRIPCgtVTlNQRUNJRklFRBAAEgsKB01JU1NJTkcQARIMCghDT0'
    '1QTEVURRACEgsKB1JFRlVTRUQQAw==');

@$core.Deprecated('Use signDescriptor instead')
const Sign$json = {
  '1': 'Sign',
  '2': [
    {
      '1': 'presence',
      '3': 1,
      '4': 1,
      '5': 14,
      '6': '.im.redpanda.client.v1.Sign.Presence',
      '10': 'presence'
    },
    {'1': 'ask', '3': 2, '4': 1, '5': 8, '10': 'ask'},
    {'1': 'last_seen', '3': 3, '4': 1, '5': 12, '10': 'lastSeen'},
    {'1': 'read', '3': 4, '4': 3, '5': 12, '10': 'read'},
    {'1': 'pad', '3': 5, '4': 1, '5': 12, '10': 'pad'},
  ],
  '4': [Sign_Presence$json],
};

@$core.Deprecated('Use signDescriptor instead')
const Sign_Presence$json = {
  '1': 'Presence',
  '2': [
    {'1': 'UNSPECIFIED', '2': 0},
    {'1': 'HERE', '2': 1},
    {'1': 'GONE', '2': 2},
  ],
};

/// Descriptor for `Sign`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List signDescriptor = $convert.base64Decode(
    'CgRTaWduEkAKCHByZXNlbmNlGAEgASgOMiQuaW0ucmVkcGFuZGEuY2xpZW50LnYxLlNpZ24uUH'
    'Jlc2VuY2VSCHByZXNlbmNlEhAKA2FzaxgCIAEoCFIDYXNrEhsKCWxhc3Rfc2VlbhgDIAEoDFII'
    'bGFzdFNlZW4SEgoEcmVhZBgEIAMoDFIEcmVhZBIQCgNwYWQYBSABKAxSA3BhZCIvCghQcmVzZW'
    '5jZRIPCgtVTlNQRUNJRklFRBAAEggKBEhFUkUQARIICgRHT05FEAI=');
