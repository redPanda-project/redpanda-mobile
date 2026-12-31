import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:redpanda/services/gallery_saver.dart';

/// A picture in full on black, to zoom into. It goes to the gallery only on
/// "Save".
class PictureView extends StatefulWidget {
  final Uint8List bytes;
  final String label;
  final GallerySaver saver;

  /// The delivery details of its message.
  final void Function(BuildContext context) onInfo;

  const PictureView({
    super.key,
    required this.bytes,
    required this.label,
    required this.saver,
    required this.onInfo,
  });

  @override
  State<PictureView> createState() => _PictureViewState();
}

class _PictureViewState extends State<PictureView> {
  String? _result;
  bool _saving = false;

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _result = null;
    });
    String result;
    try {
      await widget.saver.save(widget.bytes);
      result = 'Saved to your gallery.';
    } on GallerySaveException catch (e) {
      result = switch (e.failure) {
        GallerySaveFailure.accessDenied =>
          "Not saved. Allow access to your photos in the phone's settings.",
        GallerySaveFailure.noSpace => 'Not saved. There is no space left.',
        GallerySaveFailure.failed => 'Could not save the photo.',
      };
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    const white = Colors.white;
    final button = TextButton.styleFrom(
      foregroundColor: white,
      minimumSize: const Size(72, 48),
    );
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                tooltip: 'Close',
                color: white,
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Expanded(
              child: InteractiveViewer(
                maxScale: 5,
                child: SizedBox.expand(
                  child: Image.memory(
                    widget.bytes,
                    fit: BoxFit.contain,
                    semanticLabel: widget.label,
                    gaplessPlayback: true,
                  ),
                ),
              ),
            ),
            if (_result != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _result!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 13, color: white),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 24,
                children: [
                  TextButton(
                    style: button,
                    onPressed: _saving ? null : _save,
                    child: const Text('Save'),
                  ),
                  TextButton(
                    style: button,
                    onPressed: () => widget.onInfo(context),
                    child: const Text('Info'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
