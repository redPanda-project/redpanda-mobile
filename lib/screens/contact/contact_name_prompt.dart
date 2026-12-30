import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/screens/contact/change_name_dialog.dart';
import 'package:redpanda/services/contact_code_service.dart';
import 'package:redpanda/shared/widgets/panda_page.dart';

/// Asks who used our code and stores the name.
class ContactNamePrompt extends ConsumerStatefulWidget {
  final String conversationId;

  /// The name is stored, typed here or sent by the contact.
  final VoidCallback onSaved;

  /// Whether this is what the page shows.
  final bool shown;

  const ContactNamePrompt({
    super.key,
    required this.conversationId,
    required this.onSaved,
    this.shown = true,
  });

  @override
  ConsumerState<ContactNamePrompt> createState() => _ContactNamePromptState();
}

class _ContactNamePromptState extends ConsumerState<ContactNamePrompt> {
  final _name = TextEditingController();
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
  }

  void _finish() {
    if (_done || !mounted) return;
    _done = true;
    widget.onSaved();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    try {
      await ref
          .read(channelRepositoryProvider)
          .setName(widget.conversationId, name);
    } catch (e) {
      // The text of a database error carries the name.
      debugPrint('Saving the name failed: ${e.runtimeType}');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save the name.')),
        );
      }
      return;
    }
    _finish();
  }

  @override
  Widget build(BuildContext context) {
    final label = ref
        .watch(channelRowProvider(widget.conversationId))
        .value
        ?.label;
    // It came by itself: on as if saved, once nothing lies over this page and
    // nothing is typed.
    if (label != null &&
        label != unnamedContact &&
        _name.text.trim().isEmpty &&
        widget.shown &&
        (ModalRoute.of(context)?.isCurrent ?? true)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _finish());
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetTitle('Who scanned your code?'),
          const SizedBox(height: 20),
          TextField(
            controller: _name,
            autofocus: true,
            maxLength: maxContactNameLength,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Name of your contact',
            ),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _name.text.trim().isEmpty ? null : _save,
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}
