import 'dart:io';

import '../crypto/identity/identity.dart';

/// The identities expected at pinned addresses (MS-CA spec §3.4), read from
/// `ip:port=<64 hex digits>`, separated by commas, as the node takes them.
/// Only IPv4 addresses, which are the ones the client dials. Addresses are
/// compared as bytes and port, not as text. Java:
/// `im.redpanda.transport.SeedPins`.
final class SeedPins {
  final Map<String, Fingerprint> _pins;

  const SeedPins._(this._pins);

  static const SeedPins none = SeedPins._({});

  /// Throws [ArgumentError] for an entry that cannot be read and for an
  /// address that is there twice.
  factory SeedPins.parse(String configured) {
    final pins = <String, Fingerprint>{};
    for (final raw in configured.split(',')) {
      final entry = raw.trim();
      if (entry.isEmpty) continue;
      final match = _entry.firstMatch(entry);
      final key = match == null ? null : _keyOf(match[1]!);
      if (key == null) {
        throw ArgumentError(
          'cannot read the seed pin "$entry", expected ip:port=<64 hex digits>',
        );
      }
      final hex = match![2]!;
      final fingerprint = Fingerprint([
        for (var i = 0; i < hex.length; i += 2)
          int.parse(hex.substring(i, i + 2), radix: 16),
      ]);
      if (pins.containsKey(key)) {
        throw ArgumentError('seed pins name an address twice: "$entry"');
      }
      pins[key] = fingerprint;
    }
    return SeedPins._(pins);
  }

  static final RegExp _entry = RegExp(r'^([^=]+)=([0-9a-fA-F]{64})$');

  bool get isEmpty => _pins.isEmpty;

  /// Throws [ArgumentError] if there are pins and one of [seeds] has none or
  /// is named by a host name: it would be dialled unchecked.
  void requirePinned(List<String> seeds) {
    if (isEmpty) return;
    for (final seed in seeds) {
      if (!_pins.containsKey(_dialKey(seed))) {
        throw ArgumentError(
          'seed pins are set, but the seed "$seed" has none; every seed needs '
          'a pin and an IPv4 address',
        );
      }
    }
  }

  /// Whether `host:port` may be dialled: with pins set, an IPv4 address only,
  /// as a host name may resolve to anything.
  bool mayDial(String address) => isEmpty || _dialKey(address) != null;

  /// The identity expected on a connection dialled as [address] that has
  /// reached [remote], if either of the two is pinned.
  Fingerprint? expected(String address, (InternetAddress, int)? remote) {
    final dialled = _pins[_keyOf(address)];
    if (dialled != null || remote == null) return dialled;
    final (host, port) = remote;
    return _pins['${_ipv4(host)}:$port'];
  }

  /// [_keyOf] of an address in the form the client can dial, `a.b.c.d:port`.
  static String? _dialKey(String address) =>
      address.split(':').length == 2 ? _keyOf(address) : null;

  /// `a.b.c.d:port` for an IP address literal and a port, else null.
  static String? _keyOf(String address) {
    final colon = address.lastIndexOf(':');
    if (colon < 0) return null;
    var host = address.substring(0, colon);
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    final ip = InternetAddress.tryParse(host);
    final port = int.tryParse(address.substring(colon + 1));
    if (ip == null || port == null || port < 1 || port > 0xFFFF) return null;
    final ipv4 = _ipv4(ip);
    return ipv4 == null ? null : '$ipv4:$port';
  }

  /// The IPv4 address [ip] is or carries, mapped (`::ffff:0:0/96`) or
  /// translated (`64:ff9b::/96`).
  static String? _ipv4(InternetAddress ip) {
    final raw = ip.rawAddress;
    if (raw.length == 4) return raw.join('.');
    bool prefix(List<int> bytes) {
      for (var i = 0; i < 12; i++) {
        if (raw[i] != bytes[i]) return false;
      }
      return true;
    }

    const mapped = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff];
    const nat64 = [0, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0];
    return prefix(mapped) || prefix(nat64) ? raw.sublist(12).join('.') : null;
  }
}
