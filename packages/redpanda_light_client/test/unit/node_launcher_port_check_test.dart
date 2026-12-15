import 'package:test/test.dart';

import '../e2e/redpanda_node_launcher.dart';

/// The launcher refuses node ports inside the Linux ephemeral range before it
/// creates anything or starts a JVM — the authoritative guard behind the
/// literal scan in `e2e_port_isolation_test.dart`.
void main() {
  test('rejects a port inside the ephemeral range at construction', () {
    expect(
      () => RedPandaNodeLauncher(port: 50001),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          contains('ephemeral'),
        ),
      ),
    );
  });

  test('rejects computed and boundary ports outside 1025–32767', () {
    for (final port in [0, 1024, 32768, 50 * 1000 + 2, 0xC351, 60999, 65535]) {
      expect(
        () => RedPandaNodeLauncher.checkNodePort(port),
        throwsArgumentError,
        reason: 'port $port',
      );
    }
  });

  test('accepts ports below the ephemeral range', () {
    for (final port in [1025, 20001, 20704, 29558, 32767]) {
      expect(RedPandaNodeLauncher.checkNodePort(port), port);
    }
  });
}
