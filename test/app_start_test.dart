import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/main.dart';

import 'helpers/fake_redpanda_client.dart';

class _Client extends FakeRedPandaClient {
  final List<String> calls = [];

  @override
  Future<void> connect() async => calls.add('connect');
}

void main() {
  test(
    'without a crypto state the start connects at once and nothing else',
    () {
      final client = _Client();
      connectAtStart(
        client,
        watchPolicyStatus: () => fail('the status was watched'),
        restoreCryptoState: () => fail('the stored state was asked for'),
      );
      expect(client.calls, ['connect']);
    },
  );

  test('with one the status is watched, the stored state handed over and '
      'then connected', () async {
    final client = _Client()..keepsCryptoState = true;
    final handedOver = Completer<void>();
    connectAtStart(
      client,
      watchPolicyStatus: () => client.calls.add('watch'),
      restoreCryptoState: () {
        client.calls.add('restore');
        return handedOver.future;
      },
    );
    await pumpEventQueue();
    expect(client.calls, ['watch', 'restore']);
    handedOver.complete();
    await pumpEventQueue();
    expect(client.calls, ['watch', 'restore', 'connect']);
  });
}
