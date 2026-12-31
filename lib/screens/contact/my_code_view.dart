import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hex/hex.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/repositories/profile_repository.dart';
import 'package:redpanda/screens/contact/contact_name_prompt.dart';
import 'package:redpanda/services/contact_code_service.dart';
import 'package:redpanda/services/pairing_service.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda/shared/widgets/panda_page.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// Our code; once somebody has used it, the question who that was.
class MyCodeView extends ConsumerStatefulWidget {
  /// Whether this is what the page shows.
  final bool shown;

  const MyCodeView({super.key, this.shown = true});

  @override
  ConsumerState<MyCodeView> createState() => _MyCodeViewState();
}

class _MyCodeViewState extends ConsumerState<MyCodeView> {
  Channel? _channel;
  String? _qrData;
  bool _ready = false;
  bool _used = false;
  bool _askName = false;

  /// The code was used while something else was looked at.
  bool _toWords = false;
  bool _failed = false;
  StreamSubscription<bool>? _usedSubscription;
  StreamSubscription<bool>? _readySubscription;
  Timer? _retry;

  @override
  void initState() {
    super.initState();
    unawaited(_open(ref.read(contactCodeServiceProvider).openCode));
    // A failed registration says nothing and no event may follow.
    _retry = Timer.periodic(const Duration(seconds: 30), (_) {
      if (ref.read(connectionStatusProvider).value ==
          ConnectionStatus.connected) {
        unawaited(_ensureMailbox());
      }
    });
  }

  /// Shows the code [make] gives.
  Future<void> _open(Future<Channel> Function() make) async {
    final handles = ref.read(outboundHandleRepositoryProvider);
    final channels = ref.read(channelRepositoryProvider);
    final profile = ref.read(profileRepositoryProvider);
    try {
      final channel = await make();
      final ownName = await profile.ownName();
      // The code shown so far was used meanwhile: the name asked for is its.
      if (!mounted || _used) return;
      unawaited(_usedSubscription?.cancel());
      unawaited(_readySubscription?.cancel());
      setState(() {
        _ready = false;
        _channel = channel;
        _qrData = contactCode(ownName, HEX.encode(channel.channelSecret));
      });
      _usedSubscription = channels.watchCodeUsed(channel.id).listen((used) {
        if (used && !_used && mounted) unawaited(_onUsed(channel.id));
      });
      _readySubscription = handles.watchHasMailbox(channel.id).listen((ready) {
        if (mounted) setState(() => _ready = ready);
      });
      await _ensureMailbox();
    } catch (e) {
      debugPrint('Making the code failed (${e.runtimeType})');
      if (!mounted || _used) return;
      if (_channel == null) {
        setState(() => _failed = true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not make a new code.')),
        );
      }
    }
  }

  Future<void> _ensureMailbox() async {
    final channel = _channel;
    if (channel == null || _ready) return;
    await ref.read(contactCodeServiceProvider).ensureMailbox(channel.id);
  }

  /// On to the words if this is still being looked at, else the name.
  Future<void> _onUsed(String id) async {
    _used = true;
    var compare = false;
    try {
      final view = await ref.read(pairingServiceProvider).watch(id).first;
      compare = view is! PairingNone;
    } catch (e) {
      debugPrint('Reading the comparison failed (${e.runtimeType})');
    }
    if (!mounted) return;
    // The words bring the name; it is asked there if none has come.
    setState(() {
      if (compare) {
        _toWords = true;
      } else {
        _askName = true;
      }
    });
  }

  @override
  void dispose() {
    _retry?.cancel();
    unawaited(_usedSubscription?.cancel());
    unawaited(_readySubscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Without a node there is no mailbox; tried again once connected.
    ref.listen(connectionStatusProvider, (_, next) {
      if (next.value == ConnectionStatus.connected) {
        unawaited(_ensureMailbox());
      }
    });
    final colors = AppColors.of(context);
    final data = _qrData;
    if (_toWords &&
        widget.shown &&
        (ModalRoute.of(context)?.isCurrent ?? true)) {
      _toWords = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          context.pushReplacement('/channels/${_channel!.id}/words');
        }
      });
    }
    if (_askName) {
      return ContactNamePrompt(
        conversationId: _channel!.id,
        shown: widget.shown,
        onSaved: () => context.pushReplacement('/chat/${_channel!.id}'),
      );
    }
    if (data == null) {
      return Center(
        child: _failed
            ? Text(
                'Could not make your code.',
                style: TextStyle(color: colors.ink),
              )
            : const CircularProgressIndicator(),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
        final height = constraints.maxHeight / scale;
        // Smaller on a short page or with large text, gone if very short.
        final panda = height >= 540 ? 132.0 : (height >= 440 ? 88.0 : 0.0);
        final qr = (constraints.maxWidth - 128).clamp(120.0, 192.0);
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
          child: Column(
            children: [
              Stack(
                alignment: Alignment.topCenter,
                children: [
                  Container(
                    width: double.infinity,
                    margin: EdgeInsets.only(top: panda * 0.42),
                    padding: EdgeInsets.fromLTRB(
                      20,
                      panda == 0 ? 24 : panda * 0.58 + 16,
                      20,
                      24,
                    ),
                    decoration: BoxDecoration(
                      color: colors.brand,
                      borderRadius: BorderRadius.circular(32),
                    ),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            color: AppColors.light.sheet,
                            borderRadius: BorderRadius.circular(22),
                          ),
                          child: QrImageView(
                            data: data,
                            size: qr,
                            padding: EdgeInsets.zero,
                            eyeStyle: QrEyeStyle(
                              eyeShape: QrEyeShape.square,
                              color: AppColors.welcomeLight.ink,
                            ),
                            dataModuleStyle: QrDataModuleStyle(
                              dataModuleShape: QrDataModuleShape.square,
                              color: AppColors.welcomeLight.ink,
                            ),
                            semanticsLabel: 'Your QR code',
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _ready
                              ? 'Let your contact scan this'
                              : 'Getting your code ready…',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppColors.welcomeLight.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (panda > 0)
                    Image.asset(
                      pandaAsset,
                      height: panda,
                      excludeFromSemantics: true,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Show it only to the person you want to chat with. '
                'The code is for one contact.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: colors.soft),
              ),
              const SizedBox(height: 10),
              Text(
                'Already shown it to someone else?',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: colors.soft),
              ),
              TextButton(
                onPressed: () => unawaited(
                  _open(ref.read(contactCodeServiceProvider).newCode),
                ),
                child: const Text('New code'),
              ),
            ],
          ),
        );
      },
    );
  }
}
