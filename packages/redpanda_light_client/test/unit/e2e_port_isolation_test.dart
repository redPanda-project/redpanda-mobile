import 'dart:io';

import 'package:test/test.dart';

/// TD120: every node-backed e2e suite binds its own, hard-coded node ports
/// (T30: suite-private ports instead of a shared topology lock). Two suites
/// that copy the same range wedge each other as soon as one leaves a node
/// bound — `could not bound to port: 50590` (old range) hit ms06 and t45 that
/// way, and the t45 self-hop probe shared a port with ms08. This pins the
/// invariant on the source text so a copy-pasted range fails here, not as a
/// CI flake.
void main() {
  // Node ports live in 20000–20999; 59557/59558 are blackhole/default
  // addresses that never get bound by a test node. Every 20xxx literal in a
  // suite counts, comments included — refer to another suite's ports by
  // name, not by number.
  final portPattern = RegExp(r'\b20\d{3}\b');

  Map<int, Set<String>> portOwners(String dir) {
    final owners = <int, Set<String>>{};
    final suites = Directory(dir)
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('_test.dart'));
    for (final file in suites) {
      final name = file.uri.pathSegments.last;
      for (final match in portPattern.allMatches(file.readAsStringSync())) {
        owners.putIfAbsent(int.parse(match[0]!), () => {}).add(name);
      }
    }
    return owners;
  }

  test('no two e2e suites use the same node port', () {
    final owners = portOwners('test/e2e');
    expect(owners, isNotEmpty, reason: 'no e2e suites found under test/e2e');
    final shared = {
      for (final e in owners.entries)
        if (e.value.length > 1) e.key: e.value,
    };
    expect(shared, isEmpty, reason: 'e2e suites must use disjoint ports');
  });

  test('test node ports stay outside the ephemeral port range', () {
    // Linux hands out local ports for outbound connections from 32768–60999
    // (net.ipv4.ip_local_port_range). A fixed node port inside that range can
    // be held by any outbound socket on the host (test process, other nodes,
    // flutter_tester, CI runner), and the node then cannot bind it. So the
    // registered ports must be below 32768, and no suite may carry another
    // five-digit literal in that range (59557/59558 are never bound).
    final registered = {
      ...portOwners('test/e2e').keys,
      ...portOwners('test/lab').keys,
    };
    expect(registered, isNotEmpty);
    expect(
      registered.where((p) => p <= 1024 || p >= 32768),
      isEmpty,
      reason: 'node ports must be in 1025–32767',
    );

    final highLiteral = RegExp(r'\b[3-6]\d{4}\b');
    final offenders = <String>[];
    for (final dir in ['test/e2e', 'test/lab']) {
      final suites = Directory(dir)
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('_test.dart'));
      for (final file in suites) {
        for (final m in highLiteral.allMatches(file.readAsStringSync())) {
          final value = int.parse(m[0]!);
          if (value >= 32768 && value != 59557 && value != 59558) {
            offenders.add('${file.uri.pathSegments.last}: $value');
          }
        }
      }
    }
    expect(
      offenders,
      isEmpty,
      reason: 'fixed node ports must be below 32768 (ephemeral range)',
    );
  });
}
