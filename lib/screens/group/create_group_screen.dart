import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/shared/widgets/chat_avatar.dart';
import 'package:redpanda/shared/widgets/section_title.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// Creates a new group (MS08): pick a name plus initial members from the
/// existing 1:1 channels — invites travel over those channels
/// (Decision 8: no QR group invites in v1).
class CreateGroupScreen extends ConsumerStatefulWidget {
  const CreateGroupScreen({super.key});

  @override
  ConsumerState<CreateGroupScreen> createState() => _CreateGroupScreenState();
}

class _CreateGroupScreenState extends ConsumerState<CreateGroupScreen> {
  final _nameController = TextEditingController();
  final Set<String> _selectedChannelIds = {};
  bool _creating = false;

  VoidCallback? _stopWaiting;

  @override
  void dispose() {
    _stopWaiting?.call();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _createGroup(List<Channel> channels) async {
    final name = _nameController.text.trim();
    if (name.isEmpty || _selectedChannelIds.isEmpty || _creating) return;

    setState(() => _creating = true);
    try {
      final selected = [
        for (final channel in channels)
          if (_selectedChannelIds.contains(channel.id)) channel,
      ];
      final later = <String>[];
      final never = <String>[];
      final groupId = await ref
          .read(groupServiceProvider)
          .createGroup(
            name,
            selected,
            onInviteNotSent: (channel, {required retried}) =>
                (retried ? later : never).add(channel.label),
          );
      if (!mounted) return;
      if (later.isNotEmpty || never.isNotEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_inviteNotice(later, never))));
      }
      _openGroup(groupId);
    } catch (e) {
      // The text of a database error carries the names.
      debugPrint('Creating the group failed: ${e.runtimeType}');
      if (!mounted) return;
      setState(() => _creating = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not create the group. Please try again.'),
        ),
      );
    }
  }

  /// Replaces this page by the new group, but only while it is the page on
  /// top: a chat opened meanwhile (new-message strip) must stay. Otherwise
  /// the page waits until it is reached again and is replaced then.
  void _openGroup(String groupId) {
    final router = GoRouter.of(context);
    final here = GoRouterState.of(context).matchedLocation;
    bool onTop() =>
        router
            .routerDelegate
            .currentConfiguration
            .matches
            .last
            .matchedLocation ==
        here;
    if (onTop()) {
      context.pushReplacement('/chat/$groupId');
      return;
    }
    // Looked at only after the current pops are through: several in a row
    // pass this page without stopping at it.
    void check() => scheduleMicrotask(() {
      if (!mounted || _stopWaiting == null || !onTop()) return;
      _stopWaiting!();
      context.pushReplacement('/chat/$groupId');
    });

    router.routerDelegate.addListener(check);
    _stopWaiting = () {
      router.routerDelegate.removeListener(check);
      _stopWaiting = null;
    };
  }

  String _inviteNotice(List<String> later, List<String> never) {
    final parts = ['Group created.'];
    if (later.length == 1) {
      parts.add(
        'The invite to ${later.single} could not be sent yet; it is retried '
        'while the app is open.',
      );
    } else if (later.isNotEmpty) {
      parts.add(
        'The invites to ${later.join(', ')} could not be sent yet; they are '
        'retried while the app is open.',
      );
    }
    if (never.isNotEmpty) {
      parts.add(
        'Too large to be sent, not retried: invite to ${never.join(', ')}.',
      );
    }
    return parts.join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final channelsAsync = ref.watch(contactsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('New group')),
      body: channelsAsync.when(
        data: (channels) {
          // Invites need a counterpart mailbox to be deposited into.
          final invitable = [
            for (final channel in channels)
              if (channel.counterpartOhDescriptor != null) channel,
          ];
          return Column(
            children: [
              Expanded(
                child: ListView(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: ValueListenableBuilder(
                        valueListenable: _nameController,
                        builder: (context, value, _) {
                          final error = GroupService.nameError(
                            value.text.trim(),
                          );
                          return TextField(
                            controller: _nameController,
                            maxLength: GroupService.maxNameLength,
                            decoration: InputDecoration(
                              labelText: 'Group name',
                              errorText: error,
                              errorMaxLines: 3,
                            ),
                          );
                        },
                      ),
                    ),
                    const SectionTitle(
                      'Members (from your chats, max. '
                      '${maxNewGroupMembers - 1})',
                    ),
                    if (invitable.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'No chats with a known mailbox yet — group '
                          'invites travel over existing 1:1 chats.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    for (final channel in invitable)
                      CheckboxListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 24,
                        ),
                        value: _selectedChannelIds.contains(channel.id),
                        secondary: ChatAvatar(
                          conversationId: channel.id,
                          label: channel.label,
                          size: 44,
                        ),
                        title: Text(channel.label),
                        onChanged: (checked) {
                          setState(() {
                            if (checked == true) {
                              if (_selectedChannelIds.length + 1 <
                                  maxNewGroupMembers) {
                                _selectedChannelIds.add(channel.id);
                              }
                            } else {
                              _selectedChannelIds.remove(channel.id);
                            }
                          });
                        },
                      ),
                  ],
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: SizedBox(
                    width: double.infinity,
                    child: ValueListenableBuilder(
                      valueListenable: _nameController,
                      builder: (context, value, _) => FilledButton(
                        onPressed:
                            _creating ||
                                GroupService.nameError(value.text.trim()) !=
                                    null
                            ? null
                            : () => _createGroup(channels),
                        child: _creating
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Create group'),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) {
          debugPrint('Loading the chats failed: ${e.runtimeType}');
          return const Center(child: Text('Could not load your chats.'));
        },
      ),
    );
  }
}
