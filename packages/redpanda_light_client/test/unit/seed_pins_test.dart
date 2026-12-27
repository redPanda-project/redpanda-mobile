/// The address rules of the seed pins (`SeedPins`).
library;

import 'dart:io';

import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/network/seed_pins.dart';
import 'package:test/test.dart';

final String _hex = 'ab' * Fingerprint.length;
final Fingerprint _fingerprint = Fingerprint(
  List.filled(Fingerprint.length, 0xab),
);

SeedPins _pin(String address) => SeedPins.parse('$address=$_hex');

void main() {
  test('holds for the address dialled or reached, by bytes and port', () {
    final pins = _pin('10.0.0.1:5');
    for (final (dialled, remote, pinned) in [
      ('10.0.0.1:5', null, true),
      ('10.0.0.1:05', null, true),
      ('10.0.0.1:6', null, false),
      ('other:5', ('10.0.0.1', 5), true),
      ('other:5', ('::ffff:10.0.0.1', 5), true),
      ('other:5', ('64:ff9b::10.0.0.1', 5), true),
      ('other:5', ('10.0.0.1', 6), false),
      ('other:5', ('10.0.0.2', 5), false),
      ('other:5', ('2001:db8::10.0.0.1', 5), false),
    ]) {
      expect(
        pins.expected(
          dialled,
          remote == null ? null : (InternetAddress(remote.$1), remote.$2),
        ),
        pinned ? _fingerprint : null,
        reason: '$dialled $remote',
      );
    }
  });

  test('takes a pin in any IPv4 form and no unusable one', () {
    for (final address in ['10.0.0.1:65535', '[::ffff:10.0.0.1]:1']) {
      expect(_pin(address).isEmpty, isFalse, reason: address);
    }
    for (final address in [
      '10.0.0.1:0',
      '10.0.0.1:65536',
      '10.0.0.1',
      '[2001:db8::1]:5',
      'seed.example:5',
    ]) {
      expect(() => _pin(address), throwsArgumentError, reason: address);
    }
    expect(
      () => SeedPins.parse('10.0.0.1:5=$_hex,[::ffff:10.0.0.1]:05=$_hex'),
      throwsArgumentError,
    );
  });

  test('dials and takes as a seed only what the client can dial', () {
    final pins = _pin('10.0.0.1:5');
    expect(pins.mayDial('10.0.0.1:5'), isTrue);
    expect(pins.mayDial('10.0.0.2:5'), isTrue);
    expect(() => pins.requirePinned(['10.0.0.1:5']), returnsNormally);
    for (final address in [
      '[::ffff:10.0.0.1]:5',
      '::ffff:10.0.0.1:5',
      '64:ff9b::a00:1:5',
      'seed.example:5',
    ]) {
      expect(pins.mayDial(address), isFalse, reason: address);
      expect(
        () => pins.requirePinned([address]),
        throwsArgumentError,
        reason: address,
      );
    }
  });
}
