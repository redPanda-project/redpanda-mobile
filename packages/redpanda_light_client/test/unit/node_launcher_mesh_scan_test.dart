import 'package:test/test.dart';

import '../e2e/redpanda_node_launcher.dart';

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

  test('garbage and an over-long unterminated tail yield nothing', () {
    expect(scanConnectedPorts('', 'Connected successfully to x\n').ports, []);
    expect(scanConnectedPorts('', 'x' * 5000).carry, isEmpty);
  });
}
