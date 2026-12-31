import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/repositories/profile_repository.dart';
import 'package:redpanda/screens/contact/my_code_view.dart';
import 'package:redpanda/screens/contact/scan_view.dart';
import 'package:redpanda/services/contact_code_service.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

enum NewContactTab { scan, myCode }

/// Both ways to a new contact: scanning their code or showing ours.
class NewContactScreen extends ConsumerStatefulWidget {
  const NewContactScreen({
    super.key,
    this.initialTab = NewContactTab.scan,
    this.injectedCode,
  });

  final NewContactTab initialTab;

  /// Test hook (T140): a QR payload handed to the SAME handler a camera scan
  /// feeds ([_NewContactScreenState._processCode]), so parsing, validation
  /// and persistence run through the production join path on a device
  /// without a camera (the headless emulator duo E2E passes it as the route's
  /// `extra`). When set, the camera scanner is not started at all. Not
  /// `@visibleForTesting` only because the router (lib code) forwards it.
  final String? injectedCode;

  @override
  ConsumerState<NewContactScreen> createState() => _NewContactScreenState();
}

class _NewContactScreenState extends ConsumerState<NewContactScreen> {
  late NewContactTab _tab = widget.initialTab;
  bool _isProcessing = false;

  /// The refused code whose message still shows.
  String? _refused;

  @override
  void initState() {
    super.initState();
    final injected = widget.injectedCode;
    if (injected != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _processCode(injected);
      });
    }
  }

  Future<void> _processCode(String code) async {
    // One at a time: the camera reports a code many times a second.
    if (_isProcessing || code == _refused) return;
    // Nothing is opened over another page.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    _isProcessing = true;
    final messenger = ScaffoldMessenger.of(context);
    try {
      // Decode channel (QR v4: the code carries only the channel secret).
      final channel = await Channel.fromJson(code);
      final channels = ref.read(channelRepositoryProvider);
      if (await channels.isOwnUnusedCode(channel.id)) {
        await _refuse(messenger, code, 'This is your own code.');
        return;
      }

      // Re-scanning a QR for a channel we already joined keeps the existing
      // row (and its ratchet state) intact — see H8.
      final isNewChannel = await channels.addChannel(channel);

      // T111: hand the channel to the network worker through the ONE restore
      // entry point (full argument set), BEFORE the OH registration — the
      // rendezvous publish needs the channel's rendezvous state to exist.
      // Its own catch: a failure here must not be reported as a bad code,
      // and `MessageSyncService`'s channel-table watcher repairs it.
      try {
        await ref.read(messageSyncServiceProvider).registerChannel(channel.id);
      } catch (e) {
        debugPrint('Failed to register the joined channel: $e');
      }

      // Register our own OH for this channel in the background so it's
      // ready when we share our QR code with the counterpart later.
      unawaited(
        ref
            .read(outboundHandleRepositoryProvider)
            .ensureOwnDescriptor(ref.read(redPandaClientProvider), channel.id),
      );

      messenger.hideCurrentSnackBar();
      if (isNewChannel &&
          mounted &&
          (ModalRoute.of(context)?.isCurrent ?? true)) {
        context.pushReplacement('/channels/${channel.id}/words');
      } else if (isNewChannel) {
        // Left or covered meanwhile: only said, and ready for the next code.
        // The name as it was stored.
        final name = cleanContactName(channel.label);
        messenger.showSnackBar(
          SnackBar(
            content: Text('${name.isEmpty ? unnamedContact : name} added'),
          ),
        );
        _isProcessing = false;
      } else if (mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('You already have this contact')),
        );
        context.go('/');
      }
    } on FormatException catch (e) {
      final otherVersion =
          e.message.startsWith('Unsupported channel version') &&
          !e.message.startsWith('Unsupported channel version: null');
      await _refuse(
        messenger,
        code,
        otherVersion
            ? 'This code is from another version of the app.'
            : 'This is not a redPanda code.',
      );
    } catch (e) {
      debugPrint('Adding the contact failed (${e.runtimeType})');
      await _refuse(messenger, code, 'Could not add this contact.');
    }
  }

  /// Says why a code was not taken and goes on scanning after a moment.
  Future<void> _refuse(
    ScaffoldMessengerState messenger,
    String code,
    String why,
  ) async {
    if (!mounted) return;
    messenger.hideCurrentSnackBar();
    _refused = code;
    unawaited(
      messenger.showSnackBar(SnackBar(content: Text(why))).closed.then((_) {
        if (_refused == code) _refused = null;
      }),
    );
    await Future<void>.delayed(const Duration(seconds: 2));
    _isProcessing = false;
  }

  @override
  Widget build(BuildContext context) {
    final scanning = _tab == NewContactTab.scan;
    final theme = scanning
        ? buildAppTheme(
            Brightness.dark,
          ).copyWith(scaffoldBackgroundColor: AppColors.scanBackground)
        : Theme.of(context);
    return Theme(
      data: theme,
      child: Builder(
        builder: (context) => Scaffold(
          appBar: AppBar(
            backgroundColor: theme.scaffoldBackgroundColor,
            title: const Text('New contact'),
          ),
          body: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 6, 24, 8),
                  child: _Switch(
                    tab: _tab,
                    onChanged: (tab) => setState(() => _tab = tab),
                  ),
                ),
                Expanded(
                  child: IndexedStack(
                    index: _tab.index,
                    children: [
                      // Built only while shown: the camera runs with it.
                      scanning
                          ? ScanView(
                              useCamera: widget.injectedCode == null,
                              onCode: _processCode,
                            )
                          : const SizedBox.shrink(),
                      // Kept once opened, with the code of this visit.
                      _MyCodeOnceShown(shown: !scanning),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MyCodeOnceShown extends StatefulWidget {
  final bool shown;

  const _MyCodeOnceShown({required this.shown});

  @override
  State<_MyCodeOnceShown> createState() => _MyCodeOnceShownState();
}

class _MyCodeOnceShownState extends State<_MyCodeOnceShown> {
  bool _wasShown = false;

  @override
  Widget build(BuildContext context) {
    _wasShown = _wasShown || widget.shown;
    return _wasShown
        ? MyCodeView(shown: widget.shown)
        : const SizedBox.shrink();
  }
}

class _Switch extends StatelessWidget {
  final NewContactTab tab;
  final ValueChanged<NewContactTab> onChanged;

  const _Switch({required this.tab, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final onDark = Theme.of(context).brightness == Brightness.dark;
    const light = AppColors.light;

    Widget option(NewContactTab value, String label) {
      final selected = tab == value;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          child: Material(
            color: selected ? light.sheet : Colors.transparent,
            borderRadius: BorderRadius.circular(24),
            child: InkWell(
              borderRadius: BorderRadius.circular(24),
              onTap: () => onChanged(value),
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                alignment: Alignment.center,
                padding: const EdgeInsets.all(8),
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: selected || !onDark
                        ? light.ink
                        : AppColors.onContact,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: onDark ? Colors.white.withValues(alpha: 0.16) : light.fill,
        borderRadius: BorderRadius.circular(28),
      ),
      child: Row(
        children: [
          option(NewContactTab.scan, 'Scan'),
          const SizedBox(width: 4),
          option(NewContactTab.myCode, 'My code'),
        ],
      ),
    );
  }
}
