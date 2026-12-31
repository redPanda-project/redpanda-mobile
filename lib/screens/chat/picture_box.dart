import 'dart:math' show min;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/repositories/chat_picture_repository.dart';
import 'package:redpanda/repositories/picture_repository.dart';
import 'package:redpanda/screens/chat/picture_providers.dart';
import 'package:redpanda/services/picture_files.dart';

/// The side of the square a picture takes in a bubble.
double pictureSide(BuildContext context) =>
    min(240, MediaQuery.sizeOf(context).width - 32);

/// What there is to show of the picture of a message.
class PictureShown {
  /// The file's name once there is one to read.
  final String? name;

  /// Said in its place.
  final String? note;

  const PictureShown({this.name, this.note});

  static PictureShown of(
    Message message, {
    required bool outgoing,
    required ChatPictures? pictures,
  }) {
    // Not read yet: nothing is claimed.
    if (pictures == null) return const PictureShown();
    final row = pictures[(message.messageId ?? '', outgoing)];
    if (row == null) return const PictureShown(note: 'Photo not found.');
    final note = outgoing
        ? null
        : switch (row.state) {
            PictureState.complete => null,
            PictureState.open => 'Photo is on its way',
            PictureState.needsNewerApp => 'This photo needs a newer app.',
            _ => 'Photo did not arrive.',
          };
    return note != null
        ? PictureShown(note: note)
        : PictureShown(
            name: PictureFiles.name(
              row.conversationId,
              row.id,
              outgoing: outgoing,
            ),
          );
  }
}

/// The square of a picture in its bubble. Its size never changes, so nothing
/// moves when the file arrives.
class PictureBox extends ConsumerWidget {
  final PictureShown shown;

  /// What is read aloud for it.
  final String label;

  /// The text colour on the bubble.
  final Color color;

  const PictureBox({
    super.key,
    required this.shown,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final side = pictureSide(context);
    final name = shown.name;
    final read = name == null ? null : ref.watch(pictureBytesProvider(name));
    final Uint8List? bytes = read?.value;
    final note =
        shown.note ??
        (read != null && !read.isLoading && bytes == null
            ? 'Photo not found.'
            : null);
    Widget sentence(String text) => Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(
            width: side - 32,
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: color),
            ),
          ),
        ),
      ),
    );
    return Semantics(
      label: note == null ? label : '$label, $note',
      image: bytes != null,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: side,
        child: note != null
            ? sentence(note)
            : bytes == null
            ? null
            : Image.memory(
                bytes,
                fit: BoxFit.cover,
                cacheWidth: (side * MediaQuery.devicePixelRatioOf(context))
                    .round(),
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => sentence('Photo not found.'),
              ),
      ),
    );
  }
}

/// How an own message with a picture reads until the contact has the picture
/// in full. For display only: the stored state stays.
Message shownState(Message message, PictureRow? row) {
  if (row == null) return message;
  return switch (row.state) {
    SendState.complete => message,
    SendState.failed ||
    SendState.expired => message.copyWith(status: MessageStatus.failed),
    _ =>
      message.status == MessageStatus.delivered
          ? message.copyWith(status: MessageStatus.routed)
          : message,
  };
}
