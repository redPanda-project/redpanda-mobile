import 'package:material_ui/material_ui.dart';
import 'package:redpanda/repositories/channel_repository.dart';

const maxContactNameLength = 40;

/// Asks for another name of a contact.
Future<void> showChangeNameDialog(
  BuildContext context,
  ChannelRepository channels,
  String conversationId,
  String current,
) async {
  final name = await showDialog<String>(
    context: context,
    builder: (context) => _ChangeNameDialog(current),
  );
  if (name == null) return;
  try {
    await channels.setName(conversationId, name);
  } catch (e) {
    // The text of a database error carries the name.
    debugPrint('Saving the name failed: ${e.runtimeType}');
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Could not save the name.')));
    }
  }
}

class _ChangeNameDialog extends StatefulWidget {
  final String current;

  const _ChangeNameDialog(this.current);

  @override
  State<_ChangeNameDialog> createState() => _ChangeNameDialogState();
}

class _ChangeNameDialogState extends State<_ChangeNameDialog> {
  late final _name = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    if (name.isNotEmpty) Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Change name'),
      content: TextField(
        controller: _name,
        autofocus: true,
        maxLength: maxContactNameLength,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(labelText: 'Name of your contact'),
        onSubmitted: (_) => _save(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ValueListenableBuilder(
          valueListenable: _name,
          builder: (context, value, _) => TextButton(
            onPressed: value.text.trim().isEmpty ? null : _save,
            child: const Text('Save'),
          ),
        ),
      ],
    );
  }
}
