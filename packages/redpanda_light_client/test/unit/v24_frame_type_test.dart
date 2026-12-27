/// The protocol-24 type tables against the wire registry of the node
/// (`test/fixtures/wire-registry.md`, pinned by `command_bytes_test.dart`).
library;

import 'dart:io';

import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:test/test.dart';

/// The rows of one `## ` section, as their cells without backticks.
List<List<String>> _rows(String heading) {
  final registry = File('test/fixtures/wire-registry.md').readAsStringSync();
  final start = registry.indexOf(heading);
  expect(start, greaterThanOrEqualTo(0), reason: heading);
  final end = registry.indexOf('\n## ', start + heading.length);
  return [
    for (final line in registry.substring(start, end).split('\n'))
      if (line.startsWith('| `'))
        [
          for (final cell in line.split('|'))
            if (cell.trim().isNotEmpty) cell.trim().replaceAll('`', ''),
        ],
  ];
}

String _name(String name) => name.replaceAll('_', '').toLowerCase();

void main() {
  test('Command24 is the table of protocol 24 commands', () {
    expect(
      [
        for (final command in Command24.values)
          (
            _name(command.name),
            command.byte,
            command.limit,
            command.fromClient,
            command.toClient,
          ),
      ],
      [
        for (final [name, byte, limit, directions] in _rows(
          '## Protocol 24 commands',
        ))
          (
            _name(name),
            int.parse(byte.split(' ').first),
            int.parse(limit),
            directions.split(', ').contains('C>'),
            directions.split(', ').contains('>C'),
          ),
      ],
    );
  });

  test('HandshakeType is the table of handshake types', () {
    final types = {
      'clientHello': HandshakeType.clientHello,
      'serverHello': HandshakeType.serverHello,
      'policyOffer': HandshakeType.policyOffer,
      'identity': HandshakeType.identity,
      'needBundle': HandshakeType.needBundle,
      'verify': HandshakeType.verify,
      'finished': HandshakeType.finished,
      'alert': HandshakeType.alert,
    };
    final rows = _rows('## Protocol 24 handshake types');
    expect(
      {for (final row in rows) _name(row[0]): int.parse(row[1])},
      {for (final type in types.entries) _name(type.key): type.value},
    );
    for (var byte = 0; byte < 256; byte++) {
      expect(HandshakeType.includes(byte), types.containsValue(byte));
    }
  });

  test('the limits of the handshake types', () {
    final limits = StandardSuites.handshakeLimits;
    int of(int type) => HandshakeType.maxLength(type, limits);
    expect(of(HandshakeType.clientHello), 4096);
    expect(of(HandshakeType.serverHello), 4096);
    expect(of(HandshakeType.policyOffer), 49152);
    expect(of(HandshakeType.identity), 65536);
    expect(of(HandshakeType.needBundle), 4096);
    expect(of(HandshakeType.verify), 65536);
    expect(of(HandshakeType.finished), 4096);
    expect(of(HandshakeType.alert), 49152);
  });

  test('a command a node does not send gets at most the unknown limit', () {
    expect(Command24.receiveLimit(Command24.outboundFetchRes.byte), 262144);
    expect(Command24.receiveLimit(Command24.flaschenpostPut.byte), 65536);
    expect(Command24.receiveLimit(Command24.kademliaGet.byte), 1024);
    expect(Command24.receiveLimit(0xFE), 65536);
    expect(Command24.of(0xFE), isNull);
  });
}
