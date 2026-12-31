import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:redpanda/screens/onboarding/onboarding_screen.dart';
import 'package:redpanda/screens/home/home_screen.dart';
import 'package:redpanda/screens/chat/chat_screen.dart';
import 'package:redpanda/screens/network/network_screen.dart';
import 'package:redpanda/screens/settings/settings_screen.dart';
import 'package:redpanda/screens/channels/channel_status_screen.dart';
import 'package:redpanda/screens/channels/connection_doctor_screen.dart';
import 'package:redpanda/screens/contact/new_contact_screen.dart';
import 'package:redpanda/screens/group/create_group_screen.dart';
import 'package:redpanda/screens/group/group_info_screen.dart';
import 'package:redpanda/screens/pairing/light_screen.dart';
import 'package:redpanda/screens/pairing/words_screen.dart';
import 'package:redpanda/shared/providers.dart';

final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: '/onboarding',
    routes: [
      GoRoute(
        path: '/onboarding',
        builder: (context, state) => const OnboardingScreen(),
      ),
      GoRoute(path: '/', builder: (context, state) => const HomeScreen()),
      GoRoute(
        path: '/chat/:conversationId',
        builder: (context, state) {
          final conversationId = state.pathParameters['conversationId']!;
          return ChatScreen(conversationId: conversationId);
        },
      ),
      GoRoute(
        path: '/settings',
        builder: (context, state) => const SettingsScreen(),
      ),
      GoRoute(
        path: '/network',
        builder: (context, state) => const NetworkScreen(),
      ),
      GoRoute(
        path: '/channels/create',
        builder: (context, state) =>
            const NewContactScreen(initialTab: NewContactTab.myCode),
      ),
      GoRoute(
        path: '/channels/join',
        // `extra` is only ever set by in-process code — the emulator duo E2E
        // injects a QR payload because a headless emulator has no camera
        // (T140). A deep link cannot carry it, so the app always scans.
        builder: (context, state) => NewContactScreen(
          injectedCode: state.extra is String ? state.extra as String : null,
        ),
      ),
      GoRoute(
        path: '/channels/:conversationId/status',
        builder: (context, state) {
          final conversationId = state.pathParameters['conversationId']!;
          return ChannelStatusScreen(conversationId: conversationId);
        },
      ),
      GoRoute(
        path: '/channels/:conversationId/doctor',
        builder: (context, state) {
          final conversationId = state.pathParameters['conversationId']!;
          return ConnectionDoctorScreen(conversationId: conversationId);
        },
      ),
      GoRoute(
        path: '/channels/:conversationId/words',
        builder: (context, state) {
          final conversationId = state.pathParameters['conversationId']!;
          return WordsScreen(conversationId: conversationId);
        },
      ),
      GoRoute(
        path: '/channels/:conversationId/light',
        builder: (context, state) {
          final conversationId = state.pathParameters['conversationId']!;
          return LightScreen(conversationId: conversationId);
        },
      ),
      GoRoute(
        path: '/groups/create',
        builder: (context, state) => const CreateGroupScreen(),
      ),
      GoRoute(
        path: '/groups/:groupId/info',
        builder: (context, state) {
          final groupId = state.pathParameters['groupId']!;
          return GroupInfoScreen(groupId: groupId);
        },
      ),
    ],
    redirect: (context, state) async {
      // Check if user exists
      final db = ref.read(dbProvider);
      final users = await db.select(db.users).get();
      final userCount = users.length;

      final loggingIn = state.uri.toString() == '/onboarding';
      if (userCount == 0) {
        return '/onboarding';
      }

      if (loggingIn) {
        return '/';
      }
      return null;
    },
  );
});
