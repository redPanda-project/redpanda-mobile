import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/services/picture_picker.dart';
import 'package:redpanda/services/picture_preparation.dart';
import 'package:redpanda/services/picture_service.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The chat a picture is being picked for. Kept on the device: Android may end
/// the app while the camera or the gallery is open.
const _pickingFor = 'picture_chat';

/// The one picture above the composer of a chat, from the pick until it is
/// sent or dropped. It is held in memory only and goes with the page.
class PictureDraft extends ChangeNotifier {
  PictureDraft(this.chat, this._picker, this._prepare);

  final String chat;
  final PicturePicker _picker;
  final Future<Uint8List> Function(Uint8List) _prepare;

  /// The picture as it is sent, once it is ready.
  Uint8List? jpeg;
  bool preparing = false;

  /// Why there is none, in one sentence.
  String? error;

  /// Whether there is nothing to show.
  bool get isEmpty => jpeg == null && !preparing && error == null;

  bool _disposed = false;

  /// Counts drops and picks: an older result is thrown away.
  int _turn = 0;

  Future<void> pick(ImageSource source) async {
    await _remember(chat);
    if (_disposed) return;
    await _take(
      () => _picker.pick(source),
      camera: source == ImageSource.camera,
    );
    // A later run of the app has nothing to fetch.
    await _remember(null);
  }

  /// Shows the picture again which was picked for this chat when Android ended
  /// the app.
  Future<void> restore() async {
    try {
      final stored = await SharedPreferences.getInstance();
      if (stored.getString(_pickingFor) != chat || _disposed) return;
    } catch (e) {
      debugPrint('PictureDraft: restore (${e.runtimeType})');
      return;
    }
    await _take(() async {
      final lost = await _picker.retrieveLost();
      if (lost != null) await _remember(null);
      return lost;
    });
  }

  Future<void> _remember(String? id) async {
    try {
      final stored = await SharedPreferences.getInstance();
      id == null
          ? await stored.remove(_pickingFor)
          : await stored.setString(_pickingFor, id);
    } catch (e) {
      debugPrint('PictureDraft: remember (${e.runtimeType})');
    }
  }

  Future<void> _take(
    Future<Uint8List?> Function() get, {
    bool camera = false,
  }) async {
    if (_disposed) return;
    // Raised only with a photo or an error: a cancelled pick changes nothing.
    int? turn;
    bool stale() => _disposed || turn != _turn;
    Uint8List? original;
    try {
      original = await get();
      if (original == null || _disposed) return;
      turn = ++_turn;
      jpeg = null;
      error = null;
      preparing = true;
      notifyListeners();
      final ready = await _prepare(original);
      if (stale()) return;
      jpeg = ready;
    } on PicturePickException catch (e) {
      if (_disposed) return;
      _turn++;
      jpeg = null;
      error = e.failure != PicturePickFailure.accessDenied
          ? 'Could not get the photo.'
          : camera
          ? "Allow the camera in the phone's settings to take a photo."
          : "Allow access to your photos in the phone's settings.";
    } on PictureUnreadableException catch (e) {
      if (stale()) return;
      error = e.tooLarge
          ? 'This photo is too large.'
          : _isHeic(original!)
          ? 'This phone cannot read HEIC photos. Choose a JPEG.'
          : 'This photo cannot be read.';
    }
    preparing = false;
    notifyListeners();
  }

  static bool _isHeic(Uint8List bytes) =>
      bytes.length > 12 &&
      String.fromCharCodes(bytes, 4, 8) == 'ftyp' &&
      const {
        'heic',
        'heix',
        'heim',
        'heis',
        'hevc',
        'mif1',
        'msf1',
      }.contains(String.fromCharCodes(bytes, 8, 12));

  void drop() {
    _turn++;
    jpeg = null;
    error = null;
    preparing = false;
    notifyListeners();
  }

  /// Puts back a picture which did not go, unless a newer one is there.
  void putBack(Uint8List bytes) {
    if (_disposed) return;
    if (jpeg != null || preparing) {
      error = 'Could not send the earlier photo.';
    } else {
      jpeg = bytes;
      error = 'Could not send the photo. Try again.';
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    jpeg = null;
    super.dispose();
  }
}

/// Whether [text] is too long to go with a picture.
bool captionTooLong(String text) =>
    utf8.encode(text.trim()).length > PictureService.maxCaptionBytes;

/// The preview above the field, with the cross which drops the picture.
class PicturePreview extends StatelessWidget {
  final PictureDraft draft;
  final TextEditingController caption;

  const PicturePreview({super.key, required this.draft, required this.caption});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([draft, caption]),
    builder: (context, _) {
      final colors = AppColors.of(context);
      final jpeg = draft.jpeg;
      if (draft.isEmpty) {
        return const SizedBox.shrink();
      }
      // What holds the sending back goes first.
      final note = jpeg != null && captionTooLong(caption.text)
          ? 'The caption is too long. Shorten it to send.'
          : draft.error ?? (draft.preparing ? 'Preparing the photo…' : null);
      return Padding(
        padding: const EdgeInsets.fromLTRB(2, 2, 2, 6),
        child: Row(
          children: [
            if (jpeg != null)
              Semantics(
                label: 'Photo to send',
                image: true,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.memory(
                    jpeg,
                    width: 72,
                    height: 72,
                    fit: BoxFit.cover,
                    cacheWidth: (144 * MediaQuery.devicePixelRatioOf(context))
                        .round(),
                    gaplessPlayback: true,
                    excludeFromSemantics: true,
                  ),
                ),
              )
            else if (draft.preparing)
              const SizedBox.square(
                dimension: 48,
                child: Padding(
                  padding: EdgeInsets.all(14),
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            const SizedBox(width: 10),
            Expanded(
              child: note == null
                  ? const SizedBox.shrink()
                  : Semantics(
                      liveRegion: true,
                      child: Text(
                        note,
                        style: TextStyle(fontSize: 13, color: colors.soft),
                      ),
                    ),
            ),
            IconButton(
              tooltip: jpeg == null && !draft.preparing
                  ? 'Dismiss'
                  : 'Remove photo',
              color: colors.soft,
              icon: const Icon(Icons.close),
              onPressed: draft.drop,
            ),
          ],
        ),
      );
    },
  );
}

/// Lets the user choose between camera and gallery; null if neither.
Future<ImageSource?> choosePictureSource(BuildContext context) =>
    showModalBottomSheet<ImageSource>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (source, icon, label) in const [
                (ImageSource.camera, Icons.photo_camera_outlined, 'Camera'),
                (ImageSource.gallery, Icons.photo_library_outlined, 'Gallery'),
              ])
                ListTile(
                  leading: Icon(icon),
                  title: Text(label),
                  onTap: () => Navigator.of(context).pop(source),
                ),
            ],
          ),
        ),
      ),
    );
