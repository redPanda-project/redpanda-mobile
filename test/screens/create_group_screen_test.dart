import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/screens/group/create_group_screen.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// A service whose group appears only when the test says so.
class _SlowCreate implements GroupService {
  final done = Completer<String>();

  @override
  Future<String> createGroup(
    String name,
    List<Channel> inviteChannels, {
    void Function(Channel channel, {required bool retried})? onInviteNotSent,
  }) => done.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A service whose invites all stay unsent.
class _UnsentInvites implements GroupService {
  @override
  Future<String> createGroup(
    String name,
    List<Channel> inviteChannels, {
    void Function(Channel channel, {required bool retried})? onInviteNotSent,
  }) async {
    for (final channel in inviteChannels) {
      onInviteNotSent?.call(channel, retried: true);
    }
    return 'group';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Channel _contact(String label, int seed) => Channel(
  label: label,
  channelSecret: List.filled(32, seed),
  encryptionKey: List.filled(32, 1),
  authPublicKey: List.filled(32, seed),
  counterpartOhDescriptor: OHDescriptor(
    serverEndpoint: 'localhost:1',
    handleId: List.filled(20, seed),
    authPublicKey: List.filled(32, seed),
  ),
);

void main() {
  testWidgets('says which invites could not be sent yet', (tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const CreateGroupScreen()),
        GoRoute(path: '/chat/:id', builder: (_, _) => const Scaffold()),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          unusedCodesProvider.overrideWith((ref) => Stream.value(const {})),
          channelsProvider.overrideWith(
            (ref) => Stream.value([_contact('Bob', 2), _contact('Carol', 3)]),
          ),
          groupServiceProvider.overrideWithValue(_UnsentInvites()),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    final name = tester.widget<TextField>(find.byType(TextField));
    expect(name.maxLength, GroupService.maxNameLength);
    await tester.enterText(find.byType(TextField), 'Runde');
    await tester.tap(find.text('Bob'));
    await tester.tap(find.text('Carol'));
    await tester.tap(find.text('Create group'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Group created. The invites to Bob, Carol could not be sent yet; '
        'they are retried while the app is open.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('does not replace a chat that was opened meanwhile', (
    tester,
  ) async {
    final service = _SlowCreate();
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('overview')),
        GoRoute(
          path: '/groups/create',
          builder: (_, _) => const CreateGroupScreen(),
        ),
        GoRoute(
          path: '/chat/:id',
          builder: (_, s) => Text('chat ${s.pathParameters['id']}'),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          unusedCodesProvider.overrideWith((ref) => Stream.value(const {})),
          channelsProvider.overrideWith(
            (ref) => Stream.value([_contact('Bob', 2)]),
          ),
          groupServiceProvider.overrideWithValue(service),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    unawaited(router.push('/groups/create'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Runde');
    await tester.tap(find.text('Bob'));
    await tester.tap(find.text('Create group'));
    await tester.pump();
    unawaited(router.push('/chat/other'));
    await tester.pumpAndSettle();

    service.done.complete('group');
    await tester.pumpAndSettle();
    expect(find.text('chat other'), findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();

    expect(find.text('chat group'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('overview'), findsOneWidget);
  });

  testWidgets('does not replace the overview when passed by two pops', (
    tester,
  ) async {
    final service = _SlowCreate();
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('overview')),
        GoRoute(
          path: '/groups/create',
          builder: (_, _) => const CreateGroupScreen(),
        ),
        GoRoute(
          path: '/chat/:id',
          builder: (_, s) => Text('chat ${s.pathParameters['id']}'),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          unusedCodesProvider.overrideWith((ref) => Stream.value(const {})),
          channelsProvider.overrideWith(
            (ref) => Stream.value([_contact('Bob', 2)]),
          ),
          groupServiceProvider.overrideWithValue(service),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    unawaited(router.push('/groups/create'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Runde');
    await tester.tap(find.text('Bob'));
    await tester.tap(find.text('Create group'));
    await tester.pump();
    unawaited(router.push('/chat/other'));
    await tester.pumpAndSettle();

    service.done.complete('group');
    await tester.pumpAndSettle();
    expect(find.text('chat other'), findsOneWidget);

    router.pop();
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('overview'), findsOneWidget);
    expect(find.text('chat group'), findsNothing);
  });

  testWidgets('says that a name takes too many bytes', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          channelsProvider.overrideWith((ref) => Stream.value([])),
          unusedCodesProvider.overrideWith((ref) => Stream.value(const {})),
        ],
        child: const MaterialApp(home: CreateGroupScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '\u{6F22}' * 43);
    await tester.pump();

    expect(find.text(GroupService.nameError('\u{6F22}' * 43)!), findsOne);
    final create = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(create.onPressed, isNull);
  });
}
