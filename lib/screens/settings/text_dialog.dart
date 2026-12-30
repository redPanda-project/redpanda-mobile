import 'package:material_ui/material_ui.dart';

/// Asks for one line of text; null when cancelled. [error] says what is wrong
/// with the trimmed text and keeps it from being saved.
Future<String?> showTextDialog(
  BuildContext context, {
  required String title,
  required String label,
  required String initial,
  int? maxLength,
  String? Function(String text)? error,
}) => showDialog<String>(
  context: context,
  builder: (context) =>
      _TextDialog(title, label, initial, maxLength, error ?? (_) => null),
);

class _TextDialog extends StatefulWidget {
  final String title;
  final String label;
  final String initial;
  final int? maxLength;
  final String? Function(String text) error;

  const _TextDialog(
    this.title,
    this.label,
    this.initial,
    this.maxLength,
    this.error,
  );

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final text = _text.text.trim();
    if (widget.error(text) == null) Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: _text,
      builder: (context, value, _) => _dialog(widget.error(value.text.trim())),
    );
  }

  Widget _dialog(String? error) {
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: TextField(
        controller: _text,
        autofocus: true,
        maxLength: widget.maxLength,
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(
          labelText: widget.label,
          errorText: error,
          errorMaxLines: 3,
        ),
        onSubmitted: (_) => _save(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: error == null ? _save : null,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
