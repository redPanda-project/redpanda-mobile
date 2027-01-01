import 'dart:typed_data';

import 'package:redpanda_light_client/src/domain/picture_reference.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';

/// A piece of a picture was fetched from a mailbox of the chat
/// [conversationId], still sealed. It belongs to the batch of the chat.
class PicturePieceReceived extends StateUpdate {
  final String conversationId;
  final Uint8List bytes;

  const PicturePieceReceived({
    required this.conversationId,
    required this.bytes,
  });

  @override
  String? get batchChannelId => conversationId;
}

/// The contact of [conversationId] reported how its pictures stand. No chat
/// message and no receipt.
class PictureReportReceived extends StateUpdate {
  final String conversationId;
  final PictureReport report;

  const PictureReportReceived({
    required this.conversationId,
    required this.report,
  });

  @override
  String? get batchChannelId => conversationId;
}

/// A fetch of the own mailbox [ohId] left nothing waiting there. Comes after
/// what that fetch brought.
class MailboxDrained extends StateUpdate {
  final String conversationId;
  final List<int> ohId;

  /// When the fetch was asked.
  final int askedAtMs;

  const MailboxDrained({
    required this.conversationId,
    required this.ohId,
    required this.askedAtMs,
  });

  @override
  String? get batchChannelId => conversationId;
}
