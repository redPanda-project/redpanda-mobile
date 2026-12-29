import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/services/group_service.dart';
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
      debugPrint('Creating the group failed: $e');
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
    final channelsAsync = ref.watch(channelsProvider);
    final nameError = GroupService.nameError(_nameController.text.trim());

    return Scaffold(
      appBar: AppBar(title: const Text('New Group')),
      body: channelsAsync.when(
        data: (channels) {
          // Invites need a counterpart mailbox to be deposited into.
          final invitable = [
            for (final channel in channels)
              if (channel.counterpartOhDescriptor != null) channel,
          ];
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: TextField(
                  controller: _nameController,
                  maxLength: GroupService.maxNameLength,
                  decoration: InputDecoration(
                    labelText: 'Group name',
                    errorText: nameError,
                    errorMaxLines: 2,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Members (from your channels, max. ${maxNewGroupMembers - 1})',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
              ),
              Expanded(
                child: invitable.isEmpty
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'No channels with a known mailbox yet — group '
                            'invites travel over existing 1:1 channels.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    : ListView.builder(
                        itemCount: invitable.length,
                        itemBuilder: (context, index) {
                          final channel = invitable[index];
                          final selected = _selectedChannelIds.contains(
                            channel.id,
                          );
                          return CheckboxListTile(
                            value: selected,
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
                          );
                        },
                      ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _creating || nameError != null
                        ? null
                        : () => _createGroup(channels),
                    child: _creating
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Create group'),
                  ),
                ),
              ),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) {
          debugPrint('Loading the chats failed: $e');
          return const Center(child: Text('Could not load your chats.'));
        },
      ),
    );
  }
}
