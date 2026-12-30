import 'package:material_ui/material_ui.dart';

/// Asks before a contact is removed; true if it is to be removed.
Future<bool> confirmRemoveContact(BuildContext context, String name) async {
  final remove = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text('Remove $name?'),
      content: const Text(
        'All messages with this contact are deleted from this phone. To '
        'chat again, one of you has to scan a new code.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Remove'),
        ),
      ],
    ),
  );
  return remove == true;
}
