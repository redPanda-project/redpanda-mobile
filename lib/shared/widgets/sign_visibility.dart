import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/services/sign_service.dart';
import 'package:redpanda/shared/page_on_top.dart';

/// Tells the signs whether the app is to be seen, on whatever page.
class SignVisibility extends ConsumerStatefulWidget {
  final Widget child;

  const SignVisibility({super.key, required this.child});

  @override
  ConsumerState<SignVisibility> createState() => _SignVisibilityState();
}

class _SignVisibilityState extends ConsumerState<SignVisibility>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _report(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _report(state);

  /// `inactive` changes nothing: the notification shade over a visible app is
  /// no leaving.
  void _report(AppLifecycleState? state) {
    final visible = state == AppLifecycleState.resumed;
    if (!visible && !isInBackground(state)) return;
    unawaited(ref.read(signServiceProvider).appVisible(visible));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
