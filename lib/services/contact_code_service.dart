import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/repositories/profile_repository.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// The name of a contact nobody has named yet.
const unnamedContact = 'New contact';

/// The content of a QR code: the channel secret and the name of the one who
/// shows it, which is what the scanner calls the contact.
String contactCode(String? ownName, String channelSecretHex) {
  final name = limitOwnName(ownName ?? '');
  return jsonEncode(<String, dynamic>{
    'v': Channel.qrVersion,
    'l': name.isEmpty ? unnamedContact : name,
    'sk': channelSecretHex,
  });
}

/// The code to show to a new contact. One code is kept until somebody has
/// used it, so that looking at it does not make a chat every time.
class ContactCodeService {
  final ChannelRepository _channels;
  final Future<void> Function(String conversationId) _register;
  final OutboundHandleRepository _outboundHandles;
  final RedPandaClient _client;

  Future<Channel>? _opening;
  final Map<String, Future<bool>> _mailboxes = {};

  ContactCodeService(
    this._channels,
    this._register,
    this._outboundHandles,
    this._client,
  );

  /// The channel of the code to show.
  Future<Channel> openCode() => _opening ??= _findOrCreate().whenComplete(() {
    _opening = null;
  });

  /// Another code, for when the one shown before may have reached somebody
  /// else. The older one stays registered and becomes a contact if it is used.
  Future<Channel> newCode() => _opening ??= _create().whenComplete(() {
    _opening = null;
  });

  Future<Channel> _findOrCreate() async =>
      await _channels.unusedCode() ?? await _create();

  Future<Channel> _create() async {
    final channel = await Channel.generate(unnamedContact);
    await _channels.addOpenCode(channel);
    // T111: hand the channel to the network worker BEFORE registering our own
    // mailbox: publishing the rendezvous record needs the channel's state.
    // The channel table watcher repairs a failure.
    try {
      await _register(channel.id);
    } catch (e) {
      debugPrint('Failed to register the new channel with the worker: $e');
    }
    return channel;
  }

  /// Makes sure of our own mailbox of the code; false if that is not possible
  /// now.
  Future<bool> ensureMailbox(String conversationId) =>
      _mailboxes[conversationId] ??= _outboundHandles
          .ensureOwnDescriptor(_client, conversationId)
          .then((descriptor) => descriptor != null)
          .whenComplete(() {
            _mailboxes.remove(conversationId);
          });
}

final contactCodeServiceProvider = Provider<ContactCodeService>(
  (ref) => ContactCodeService(
    ref.watch(channelRepositoryProvider),
    (id) => ref.read(messageSyncServiceProvider).registerChannel(id),
    ref.watch(outboundHandleRepositoryProvider),
    ref.watch(redPandaClientProvider),
  ),
);
