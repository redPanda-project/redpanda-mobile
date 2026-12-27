import 'dart:typed_data';

import 'package:test/test.dart';

import '../helpers/scripted_socket.dart';

void main() {
  // The random bytes after command 3 start like a deposit frame of 200 bytes.
  final activation = [
    3,
    ...[141, 0, 0, 0, 200],
    ...List<int>.filled(27, 9),
  ];
  final stream = [
    ...Uint8List(30), // client hello
    1, // request public key
    ...activation,
    ...[142, 0, 0, 0, 2, 7, 8], // a frame
    5, // ping
  ];

  for (final chunk in [1, 7, stream.length]) {
    test('reads the bytes after command 3 as part of it, written in chunks '
        'of $chunk', () {
      final frames = <(int, List<int>)>[];
      final socket = _RecordingSocket()
        ..onCommandFrame = (command, payload) =>
            frames.add((command, payload.toList()));

      for (var at = 0; at < stream.length; at += chunk) {
        final end = at + chunk < stream.length ? at + chunk : stream.length;
        socket.add(stream.sublist(at, end));
      }

      expect(socket.singles, [1, 5]);
      expect(frames, hasLength(1));
      expect(frames.single.$1, 142);
      expect(frames.single.$2, [7, 8]);
    });
  }
}

class _RecordingSocket extends ScriptedSocket {
  final singles = <int>[];

  @override
  void onSingleByte(int command) => singles.add(command);
}
