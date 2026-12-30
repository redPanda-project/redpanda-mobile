import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// Locations of the pages in the stack, bottom first.
List<String> pageStack(GoRouter router) => [
  for (final match in router.routerDelegate.currentConfiguration.matches)
    match.matchedLocation,
];

/// Whether the page at [location] is the one on top.
bool isOnTop(GoRouter router, String location) {
  final stack = pageStack(router);
  return stack.isNotEmpty && stack.last == location;
}

/// Whether nothing of the app is to be seen.
bool isInBackground(AppLifecycleState? state) =>
    state == AppLifecycleState.paused ||
    state == AppLifecycleState.hidden ||
    state == AppLifecycleState.detached;
