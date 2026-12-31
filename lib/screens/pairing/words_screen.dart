import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/screens/contact/contact_name_prompt.dart';
import 'package:redpanda/screens/contact/remove_contact_dialog.dart';
import 'package:redpanda/screens/pairing/aurora_sky.dart';
import 'package:redpanda/domain/aurora_look.dart';
import 'package:redpanda/services/contact_code_service.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/pairing_service.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/page_on_top.dart';

final pairingViewProvider = StreamProvider.autoDispose
    .family<PairingView, String>(
      (ref, conversationId) =>
          ref.watch(pairingServiceProvider).watch(conversationId),
    );

/// Colours of the page, the same in light and dark: it is always night.
@visibleForTesting
abstract final class PairingColors {
  static const ground = Color(0xFF07080F);

  /// Lies under all text over the light.
  static const veil = Color(0xB807080F);
  static const text = Color(0xFFFFFFFF);
  static const soft = Color(0xFFD5DAE8);
  static const red = Color(0xFF7A1F0A);
  static const ink = Color(0xFF10131F);
}

/// The comparison of words with a new contact.
class WordsScreen extends ConsumerStatefulWidget {
  final String conversationId;

  const WordsScreen({super.key, required this.conversationId});

  @override
  ConsumerState<WordsScreen> createState() => _WordsScreenState();
}

class _WordsScreenState extends ConsumerState<WordsScreen> {
  late final Timer _longTimer;
  bool _long = false;
  bool _different = false;
  bool _naming = false;
  bool _busy = false;
  bool _onTop = true;

  /// The removal under way, of a chat whose comparison had [_hadFailed].
  bool _removing = false;
  bool _hadFailed = false;

  /// The user has left this page.
  bool _left = false;

  /// What the page shows. For a moment after it changes, its buttons do not
  /// answer: a second tap would land on whatever is there now.
  (Type, bool)? _shown;
  Timer? _unlock;

  String get _chat => '/chat/${widget.conversationId}';

  @override
  void initState() {
    super.initState();
    _longTimer = Timer(
      const Duration(minutes: 2),
      () => setState(() => _long = true),
    );
  }

  @override
  void dispose() {
    _longTimer.cancel();
    _unlock?.cancel();
    super.dispose();
  }

  void _toChat() {
    final router = GoRouter.of(context);
    if (pageStack(router).contains(_chat)) {
      router.pop();
    } else {
      router.pushReplacement(_chat);
    }
  }

  /// [askName]: we showed the code and do not know who used it.
  Future<void> _same(bool askName) async {
    if (_busy || _different) return;
    _busy = true;
    try {
      await ref
          .read(pairingServiceProvider)
          .confirmCompared(widget.conversationId);
    } catch (e) {
      debugPrint('Confirming the words failed (${e.runtimeType})');
      _say('Could not save this.');
      return;
    } finally {
      _busy = false;
    }
    if (!mounted || !_onTop) return;
    if (askName) {
      setState(() => _naming = true);
    } else {
      _toChat();
    }
  }

  VoidCallback _unlessJustChanged(VoidCallback action) => () {
    if (!(_unlock?.isActive ?? false)) action();
  };

  Future<void> _removeAndRestart(String name, {required bool failed}) async {
    if (_busy) return;
    _busy = true;
    final router = GoRouter.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final here = '/channels/${widget.conversationId}/words';
    final sync = ref.read(messageSyncServiceProvider);
    try {
      if (!await confirmRemoveContact(context, name) || !mounted) return;
      setState(() {
        _removing = true;
        _hadFailed = failed;
      });
      await sync.removeContact(widget.conversationId);
    } catch (e) {
      debugPrint('Removing the contact failed (${e.runtimeType})');
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not remove the contact.')),
      );
      if (mounted) setState(() => _removing = false);
      return;
    } finally {
      _busy = false;
    }
    if (_left) return;
    // A chat below this page leaves for the overview by itself.
    if (isOnTop(router, here) || isOnTop(router, '/')) {
      _openNewContact(router);
    }
  }

  /// The new-contact page above the overview. A push right after `go` would
  /// be lost, so it waits until the overview is there.
  static void _openNewContact(GoRouter router) {
    void push() {
      if (!isOnTop(router, '/')) return;
      router.routerDelegate.removeListener(push);
      scheduleMicrotask(() => unawaited(router.push('/channels/join')));
    }

    router.routerDelegate.addListener(push);
    router.go('/');
    push();
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.conversationId;
    _onTop = ModalRoute.of(context)?.isCurrent ?? true;
    ref.listen(pairingViewProvider(id), (previous, next) {
      if (previous?.value is PairingWaiting &&
          next.value is PairingWords &&
          _onTop &&
          !isInBackground(WidgetsBinding.instance.lifecycleState)) {
        unawaited(HapticFeedback.vibrate());
      }
    });
    final view = ref.watch(pairingViewProvider(id)).value;
    final channel = ref.watch(channelRowProvider(id)).value;

    if (_naming) {
      return Scaffold(
        appBar: AppBar(),
        body: ContactNamePrompt(conversationId: id, onSaved: _toChat),
      );
    }

    final unnamed = channel?.label == unnamedContact;
    final name = channel == null || unnamed ? null : channel.label;
    // Only the one who showed the code may not know who this is.
    final askName = unnamed && channel?.authPrivateKey != null;
    // While removing, the chat goes away under the red page, which stays.
    final failed = _removing ? _hadFailed : view is PairingFailed;
    final red = _removing || failed || view is PairingWords && _different;
    final shown = view == null
        ? null
        : (red ? PairingFailed : view.runtimeType, failed);
    if (shown != null && shown != _shown) {
      if (_shown != null) {
        _unlock?.cancel();
        _unlock = Timer(const Duration(milliseconds: 500), () {});
      }
      _shown = shown;
    }

    final page = Theme(
      data: buildAppTheme(Brightness.dark, colors: AppColors.welcomeDark),
      child: Scaffold(
        backgroundColor: red ? PairingColors.red : PairingColors.ground,
        body: Stack(
          children: [
            if (!red)
              Positioned.fill(
                child: AuroraSky(
                  look: view is PairingWords
                      ? AuroraLook.from(view.light)
                      : AuroraLook.waiting,
                  power: view is PairingWords ? 1.15 : 0.22,
                  moving: _onTop,
                ),
              ),
            SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: IconButton(
                      tooltip: 'Back',
                      style: IconButton.styleFrom(
                        backgroundColor: PairingColors.veil,
                        foregroundColor: PairingColors.text,
                      ),
                      icon: const Icon(Icons.arrow_back),
                      onPressed: () {
                        _left = true;
                        context.canPop() ? context.pop() : context.go('/');
                      },
                    ),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) => SingleChildScrollView(
                        // A new one for each state, from its top.
                        key: ValueKey(shown),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: constraints.maxHeight,
                          ),
                          child: Column(
                            // The red page has its text at the top.
                            mainAxisAlignment: red
                                ? MainAxisAlignment.spaceBetween
                                : MainAxisAlignment.end,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: red
                                ? _redPage(channel?.label ?? '', failed: failed)
                                : _overLight(
                                    view,
                                    name,
                                    askName,
                                    roomy: constraints.maxHeight > 600,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _left = true;
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: 'Compare words',
          child: page,
        ),
      ),
    );
  }

  List<Widget> _overLight(
    PairingView? view,
    String? name,
    bool askName, {
    required bool roomy,
  }) {
    final List<Widget> content;
    switch (view) {
      case PairingWaiting():
        content = [
          const _Title('Code scanned'),
          const SizedBox(height: 10),
          const _Body(
            'Your phones are looking for each other. This can take a moment.',
          ),
          if (_long) ...const [
            SizedBox(height: 10),
            _Body(
              'Taking long? A code works only once. Ask for a new one if it '
              'was used before.',
            ),
          ],
          SizedBox(height: roomy ? 140 : 32),
          _Button(
            'Go to my chats',
            onPressed: _unlessJustChanged(() => context.go('/')),
          ),
        ];
      case PairingWords(:final words):
        content = [
          _Title(
            name == null ? 'You are connected' : 'You and $name are connected',
          ),
          const SizedBox(height: 12),
          _Body(
            'Does ${name ?? 'your contact'} see the same light and these '
            'words?',
          ),
          const SizedBox(height: 16),
          Semantics(
            label: 'Words: ${words.join(', ')}',
            excludeSemantics: true,
            child: Text(
              '${words[0]}, ${words[1]},\n${words[2]}, ${words[3]}',
              key: const Key('pairing-words'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                height: 1.35,
                color: PairingColors.text,
              ),
            ),
          ),
          const SizedBox(height: 32),
          _Button(
            'Yes, the same',
            main: true,
            onPressed: _unlessJustChanged(() => _same(askName)),
          ),
          const SizedBox(height: 10),
          _Button(
            'No, it is different',
            onPressed: _unlessJustChanged(() {
              if (!_busy) setState(() => _different = true);
            }),
          ),
        ];
      default:
        return const [];
    }
    return [
      // The veil fades in above the text and moves with it.
      const SizedBox(
        height: 64,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x0007080F), PairingColors.veil],
            ),
          ),
        ),
      ),
      ColoredBox(
        color: PairingColors.veil,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: content,
          ),
        ),
      ),
    ];
  }

  List<Widget> _redPage(String name, {required bool failed}) {
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 32, 24, 48),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Align(
              alignment: Alignment.centerLeft,
              child: ExcludeSemantics(
                child: CircleAvatar(
                  radius: 36,
                  backgroundColor: PairingColors.text,
                  child: Icon(Icons.close, size: 40, color: PairingColors.red),
                ),
              ),
            ),
            const SizedBox(height: 24),
            _Title(
              failed
                  ? 'The words could not be compared'
                  : 'Do not write anything yet',
              align: TextAlign.start,
            ),
            if (!failed) ...const [
              SizedBox(height: 14),
              _Body(
                'Different words mean that somebody else may be in between '
                'and could read along.',
                align: TextAlign.start,
              ),
            ],
            const SizedBox(height: 14),
            const _Body(
              'Remove this contact and scan a new code, best when you are '
              'in the same room.',
              align: TextAlign.start,
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_removing) ...const [
              Center(
                child: SizedBox.square(
                  dimension: 24,
                  child: CircularProgressIndicator(
                    strokeWidth: 3,
                    color: PairingColors.text,
                    semanticsLabel: 'Removing the contact',
                  ),
                ),
              ),
              SizedBox(height: 16),
            ],
            _Button(
              'Remove and start again',
              main: true,
              ink: PairingColors.red,
              onPressed: _removing
                  ? null
                  : _unlessJustChanged(
                      () => _removeAndRestart(name, failed: failed),
                    ),
            ),
            const SizedBox(height: 10),
            _Button(
              failed ? 'Go to my chats' : 'Look again',
              onPressed: _removing
                  ? null
                  : _unlessJustChanged(
                      failed
                          ? () => context.go('/')
                          : () {
                              if (!_busy) setState(() => _different = false);
                            },
                    ),
            ),
          ],
        ),
      ),
    ];
  }
}

class _Title extends StatelessWidget {
  final String text;
  final TextAlign align;

  const _Title(this.text, {this.align = TextAlign.center});

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    // Said when it changes, as when the words have arrived.
    liveRegion: true,
    child: Text(
      text,
      textAlign: align,
      // A long word still fits on a small phone.
      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.7),
      style: const TextStyle(
        fontSize: 30,
        fontWeight: FontWeight.w700,
        height: 1.2,
        color: PairingColors.text,
      ),
    ),
  );
}

class _Body extends StatelessWidget {
  final String text;
  final TextAlign align;

  const _Body(this.text, {this.align = TextAlign.center});

  @override
  Widget build(BuildContext context) => Text(
    text,
    textAlign: align,
    style: const TextStyle(
      fontSize: 16,
      height: 1.45,
      color: PairingColors.soft,
    ),
  );
}

/// Filled white for the main action, else outlined.
class _Button extends StatelessWidget {
  final String label;
  final bool main;
  final Color ink;
  final VoidCallback? onPressed;

  const _Button(
    this.label, {
    required this.onPressed,
    this.main = false,
    this.ink = PairingColors.ink,
  });

  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: onPressed,
    style: OutlinedButton.styleFrom(
      minimumSize: const Size.fromHeight(54),
      padding: const EdgeInsets.all(12),
      backgroundColor: main ? PairingColors.text : null,
      foregroundColor: main ? ink : PairingColors.text,
      side: BorderSide(
        color: main ? PairingColors.text : const Color(0x8CFFFFFF),
        width: 1.5,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    child: Text(
      label,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
    ),
  );
}
