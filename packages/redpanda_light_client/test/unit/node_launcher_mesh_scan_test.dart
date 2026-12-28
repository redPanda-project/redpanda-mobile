import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:test/test.dart';

import '../e2e/redpanda_node_launcher.dart';
import '../e2e/test_helpers.dart';

/// The stdout parser behind `waitForNodeMesh` (T214), against redpandaj's
/// `ConnectionHandler` line `Connected successfully to {}:{} (KadId: {})`.
void main() {
  String line(String host, int port) =>
      '2026-12-21 13:26:05,001 [Sel] INFO  im.redpanda.transport.'
      'ConnectionHandler - Connected successfully to $host:$port '
      '(KadId: viZaK1WjTq)\n';

  test('IPv4 and IPv6 literals; port 0 (light client) is skipped', () {
    final scan = scanConnectedPorts(
      '',
      line('127.0.0.1', 20591) +
          line('0:0:0:0:0:0:0:1', 20592) +
          line('::1', 20593) +
          line('null', 0),
    );
    expect(scan.ports, [20591, 20592, 20593]);
    expect(scan.carry, isEmpty);
  });

  test('a line split across two chunks is completed by the next one', () {
    final full = line('127.0.0.1', 20591);
    final first = scanConnectedPorts('', full.substring(0, 70));
    expect(first.ports, isEmpty);
    final second = scanConnectedPorts(first.carry, full.substring(70));
    expect(second.ports, [20591]);
    expect(second.carry, isEmpty);
  });

  String line24(
    String host,
    int port, {
    String fingerprint = '9f2ac4e1b7',
    String tail = 'suite L-H1',
  }) =>
      '2026-12-28 13:26:05,001 [link24] INFO  im.redpanda.transport.LinkV24 - '
      'protocol 24 link established with $host:$port, fingerprint '
      '$fingerprint, $tail\n';

  test('protocol 24 links: IPv4, IPv6 and a sunset suite', () {
    final scan = scanConnectedPorts(
      '',
      line24('127.0.0.1', 20591) +
          line24('0:0:0:0:0:0:0:1', 20592, tail: 'suite L-H2') +
          line24('::1', 20593, tail: 'suite L-H1 (SUNSET)'),
    );
    expect(scan.ports, [20591, 20592, 20593]);
  });

  test('a light client and an ephemeral port are no link of nodes', () {
    final scan = scanConnectedPorts(
      '',
      line24('127.0.0.1', 20591, fingerprint: 'none (light client)') +
          line24('127.0.0.1', 0) +
          line24('127.0.0.1', 51234),
    );
    expect(scan.ports, isEmpty);
  });

  test('both protocols in one log, split inside a protocol 24 line', () {
    final full = line('127.0.0.1', 20591) + line24('127.0.0.1', 20592);
    final cut = full.length - 40;
    final first = scanConnectedPorts('', full.substring(0, cut));
    expect(first.ports, [20591]);
    final second = scanConnectedPorts(first.carry, full.substring(cut));
    expect(second.ports, [20592]);
    expect(second.carry, isEmpty);
  });

  test('relay ids come from the logged fingerprint and the bundles', () {
    final fingerprint = Fingerprint(List.generate(32, (i) => i));
    expect(
      nodeIdsByPort(
        {20591: '0001020304050607', 20592: 'ffff', 20593: null},
        [fingerprint],
      ),
      {20591: '000102030405060708090a0b0c0d0e0f10111213'},
    );
  });

  group('the first key bundle', () {
    const newIdentity =
        'WARN OwnIdentityStartup - no identity anchor at ./data/a: a new '
        'identity will be created';
    const bundle = 'INFO OwnIdentityStartup - new key bundle: seq=1';

    test('is outstanding for a new identity until it is logged', () async {
      final watch = KeyBundleWatch()..line(newIdentity);
      expect(watch.outstanding, isTrue);
      watch.line(bundle);
      expect(watch.outstanding, isFalse);
      await watch.logged;
    });

    test('names the fingerprint of the node', () {
      final watch = KeyBundleWatch()
        ..line(
          'INFO OwnIdentityStartup - new key bundle: fingerprint '
          '9f2ac4e1b7003d5a, seq 1',
        );
      expect(watch.fingerprint, '9f2ac4e1b7003d5a');
    });

    test('is not waited for with a stored identity', () {
      final watch = KeyBundleWatch()..line('INFO protocol 24 switch on: x');
      expect(watch.outstanding, isFalse);
    });
  });

  test('garbage and an over-long unterminated tail yield nothing', () {
    expect(scanConnectedPorts('', 'Connected successfully to x\n').ports, []);
    expect(scanConnectedPorts('', 'x' * 5000).carry, isEmpty);
  });
}
