@Tags(['e2e'])
library;

import 'package:test/test.dart';
import 'redpanda_node_launcher.dart';
import 'dart:io';

void main() async {
  final jarAvailable = e2eJarAvailable();

  group('E2E Node Launcher', () {
    late RedPandaNodeLauncher launcher;
    final port = 20001;

    setUp(() {
      launcher = RedPandaNodeLauncher(port: port);
    });

    tearDown(() async {
      await launcher.stop();
    });

    test('kill() ends the node hard, and it starts again afterwards', () async {
      await launcher.start();
      final exitCode = launcher.exitCode!;

      await launcher.kill();
      // Ended by signal 9. An orderly stop lets the JVM exit with 143.
      expect(await exitCode, -9);

      // kill() removed the working directory; start() makes a new one.
      await launcher.start();
      final socket = await Socket.connect('127.0.0.1', port);
      await socket.close();
    }, skip: jarAvailable ? null : 'RedPanda JAR not found');

    test(
      'starts and stops the java process',
      () async {
        await launcher.start();

        // Verify port is open (simple socket connect)
        final socket = await Socket.connect('127.0.0.1', port);
        expect(socket, isNotNull);
        await socket.close();
      },
      skip: jarAvailable
          ? null
          : 'RedPanda JAR not found - verify references/redPandaj/target/redpanda.jar exists',
    );
  });
}
