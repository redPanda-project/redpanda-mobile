import 'dart:io';

import 'package:test/test.dart';

/// TD120: every node-backed e2e/lab suite binds its own, hard-coded node
/// ports (T30: suite-private ports instead of a shared topology lock). Two
/// suites that copy the same range wedge each other as soon as one leaves a
/// node bound — `could not bound to port: 50590` (old range) hit ms06 and t45
/// that way, and the t45 self-hop probe shared a port with ms08.
///
/// What this reads, and what it does not: it is a static check over source
/// LITERALS only. It finds ports in port contexts — an identifier containing
/// `port`/`Port` (`nodePort`, `relayPorts`, `basePort`, `port:` arguments)
/// assigned a numeric literal or a list of them, and `'127.0.0.1:NNNN'` /
/// `'localhost:NNNN'` strings — with `_` digit separators normalised, in every
/// .dart file under test/e2e and test/lab, line comments excluded. Ports that
/// are computed (`basePort + i`, `nodePort++`, arithmetic, hex, strings put
/// together at runtime) are invisible here. The authoritative guard against
/// ports in the ephemeral range is the runtime check in
/// `RedPandaNodeLauncher.checkNodePort` (test/e2e/redpanda_node_launcher.dart),
/// which every test node passes through; it is tested in
/// `node_launcher_port_check_test.dart`. This file adds the one thing the
/// runtime check cannot see: two suites claiming the same port.
void main() {
  test('extractor finds port literals and ignores unrelated numbers', () {
    const sample = '''
      // const commented = 20999;
      const basePort = 20_700;
      final int nodePort = 20003;
      const relayPorts = [20591, 20_592];
      RedPandaNodeLauncher(port: 20001);
      final seed = '127.0.0.1:20010';
      final other = 'localhost:2_0011';
      const maxWaitMs = 45000;
      const transport = 12345;
      await waitFor(maxWaitMs: 40000);
    ''';
    expect(portLiterals(sample), {
      20700,
      20003,
      20591,
      20592,
      20001,
      20010,
      20011,
    });
  });

  test('no two e2e/lab files use the same node port', () {
    final owners = portOwners(const ['test/e2e', 'test/lab']);
    expect(
      owners,
      isNotEmpty,
      reason: 'no port literals found under test/e2e and test/lab',
    );
    final shared = {
      for (final e in owners.entries)
        if (e.value.length > 1) e.key: e.value,
    };
    expect(shared, isEmpty, reason: 'e2e/lab suites must use disjoint ports');
  });

  test('port literals stay outside the ephemeral port range', () {
    // Linux hands out local ports for outbound connections from 32768–60999
    // (net.ipv4.ip_local_port_range). A fixed node port inside that range can
    // be held by any outbound socket on the host, and the node then cannot
    // bind it. Early feedback only: the launcher rejects such ports at runtime
    // whatever their source.
    final offenders = [
      for (final e in portOwners(const ['test/e2e', 'test/lab']).entries)
        if (e.key < 1025 || e.key > 32767) '${e.key}: ${e.value.join(', ')}',
    ];
    expect(
      offenders,
      isEmpty,
      reason: 'node ports must be in 1025–32767 (below the ephemeral range)',
    );
  });
}

const _number = r'\d[\d_]*';
final _portAssignment = RegExp(
  // `nodePort = 20003`, `relayPorts = [20591, 20592]`, `port: 20001`.
  // `port...` or `...Port...` only, so transport/report/support never match.
  r'\b(?:port\w*|\w*Port\w*)\s*[=:]\s*(' + _number + r'|\[[\d_,\s]*\])',
);
final _hostPort = RegExp(r'(?:127\.0\.0\.1|localhost):(' + _number + r')');
final _digits = RegExp(_number);
final _lineComment = RegExp(r'//.*$', multiLine: true);

/// Port literals in [source] (see the file comment for what counts).
Set<int> portLiterals(String source) {
  final code = source.replaceAll(_lineComment, '');
  final ports = <int>{};
  void add(String literal) => ports.add(int.parse(literal.replaceAll('_', '')));
  for (final m in _portAssignment.allMatches(code)) {
    for (final d in _digits.allMatches(m[1]!)) {
      add(d[0]!);
    }
  }
  for (final m in _hostPort.allMatches(code)) {
    add(m[1]!);
  }
  return ports;
}

/// Port literal → the files (relative paths) that contain it.
Map<int, Set<String>> portOwners(List<String> dirs) {
  final owners = <int, Set<String>>{};
  for (final dir in dirs) {
    final files = Directory(dir)
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'));
    for (final file in files) {
      for (final port in portLiterals(file.readAsStringSync())) {
        owners.putIfAbsent(port, () => {}).add(file.path);
      }
    }
  }
  return owners;
}
