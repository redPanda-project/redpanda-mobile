/// A scripted in-memory full node for the golden tests (T189 / MS-CA
/// phase 1): speaks protocol 23 against the light client with FIXED node keys
/// and with the reference cryptography only — no code under test is involved
/// on the node side.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'reference_crypto.dart';

/// One encrypted frame the client sent, as the reference decoded it.
class ClientFrame {
  ClientFrame({
    required this.raw,
    required this.counter,
    required this.plaintext,
  });

  /// The complete frame bytes `[4 length][12 nonce][ct + tag]`.
  final Uint8List raw;

  /// Position of the frame in the client → node direction (0-based).
  final int counter;
  final Uint8List plaintext;
}

/// A `[command][4 length BE][protobuf]` command the client sent encrypted.
class ClientCommand {
  ClientCommand(this.command, this.payload);
  final int command;
  final Uint8List payload;
}

class ReferenceNode implements Socket {
  /// Fixed node identity: Ed25519 seed, X25519 private key and the ephemeral
  /// X25519 private key of the connection's key exchange.
  static final Uint8List identitySignSeed = pattern(32, 0xa0, 3);
  static final Uint8List identityEncryptionPrivate = pattern(32, 0x31, 5);
  static final Uint8List ephemeralPrivate = pattern(32, 0x47, 11);

  /// Client → node commands that carry `[4 length][protobuf]`; every other
  /// command byte in the stream is a single byte.
  static const Set<int> _framedCommands = {
    8, 120, 121, 122, 130, 141, 142, 150, 152, 156, 159, //
  };

  ReferenceNode._();

  /// A node with the fixed keys above. [signSeed] replaces the Ed25519
  /// identity seed (and with it the verify key and the node id) for tests
  /// that need a node whose verify key sorts on a chosen side of the
  /// client's.
  static Future<ReferenceNode> create({List<int>? signSeed}) async {
    final node = ReferenceNode._();
    node.verifyKey = await refEd25519Public(signSeed ?? identitySignSeed);
    node.encryptionPublicKey = await refX25519Public(identityEncryptionPrivate);
    node.ephemeralPublic = await refX25519Public(ephemeralPrivate);
    return node;
  }

  late final Uint8List verifyKey;
  late final Uint8List encryptionPublicKey;
  late final Uint8List ephemeralPublic;

  /// `[32 verifyKey][32 encryptionPublicKey]`.
  Uint8List get publicExport => cat([verifyKey, encryptionPublicKey]);

  /// `SHA-256(verifyKey)[0..20]`.
  Uint8List get nodeId => Uint8List.sublistView(refSha256(verifyKey), 0, 20);

  // --- what the client sent -------------------------------------------

  /// The client's 30-byte plaintext hello.
  Uint8List? clientHello;

  /// The client's 64-byte public export.
  Uint8List? clientExport;

  /// The client's ephemeral X25519 public key.
  Uint8List? clientEphemeral;

  /// Every byte the client wrote after the plaintext key exchange.
  final BytesBuilder clientCipherStream = BytesBuilder();
  final List<ClientFrame> clientFrames = [];
  final List<int> clientPlainCommandBytes = [];
  final List<ClientCommand> clientCommands = [];

  /// Single-byte commands (PING = 5, PONG = 6, request peer list = 7, …) in
  /// arrival order.
  final List<int> clientSingleByteCommands = [];

  /// Called for every complete framed command of the client.
  void Function(ClientCommand command)? onCommand;

  /// Any failure on the node side (a client frame the reference could not
  /// authenticate, an unexpected hello, …). Tests assert that this stays null.
  Object? failure;

  // --- key schedule (reference) -----------------------------------------

  Uint8List? sharedSecret;
  Uint8List? clientKey;
  Uint8List? serverKey;
  int _serverCounter = 0;
  int _clientCounter = 0;

  /// Completes once the reference has derived the transport keys.
  final Completer<void> keysReady = Completer<void>();

  /// When false, the node does not send its first encrypted PING by itself.
  bool sendInitialPing = true;

  final StreamController<Uint8List> _incoming = StreamController<Uint8List>();
  final List<int> _buffer = [];
  Future<void> _chain = Future.value();
  bool _helloAnswered = false;
  bool _exportSent = false;
  bool _activateSent = false;

  void _reply(List<int> data) {
    if (!_incoming.isClosed) _incoming.add(Uint8List.fromList(data));
  }

  /// Sends raw bytes to the client (for example a frame built by a test).
  void sendRaw(List<int> data) => _reply(data);

  /// Encrypts [plaintext] with the reference under the node → client key and
  /// the next counter, sends it and returns the frame bytes.
  Future<Uint8List> sendEncrypted(List<int> plaintext) async {
    final frame = await refTransportFrame(
      key: serverKey!,
      counter: _serverCounter++,
      plaintext: plaintext,
    );
    _reply(frame);
    return frame;
  }

  /// Sends `[command][4 length][protobuf]` encrypted.
  Future<void> sendCommand(int command, List<int> protobuf) {
    return sendEncrypted(
      cat([
        [command],
        u32(protobuf.length),
        protobuf,
      ]),
    );
  }

  @override
  void add(List<int> data) {
    final copy = Uint8List.fromList(data);
    _chain = _chain.then((_) => _consume(copy)).catchError((Object e) {
      failure ??= e;
    });
  }

  Future<void> _consume(Uint8List data) async {
    _buffer.addAll(data);
    if (clientKey != null) {
      // Everything after the key exchange is encrypted frames.
      clientCipherStream.add(data);
      await _consumeFrames();
      return;
    }

    if (!_helloAnswered) {
      if (_buffer.length < 30) return;
      clientHello = Uint8List.fromList(_buffer.sublist(0, 30));
      _buffer.removeRange(0, 30);
      _helloAnswered = true;
      // Node hello: magic, protocol 23, node type 0, node id, port.
      _reply(
        cat([
          'k3gV'.codeUnits,
          [23, 0],
          nodeId,
          Uint8List(4),
        ]),
      );
    }

    while (_buffer.isNotEmpty) {
      if (clientKey != null) {
        throw StateError('client bytes straddle the key exchange');
      }
      final command = _buffer[0];
      if (command == 1) {
        // REQUEST_PUBLIC_KEY: answer with our export and ask for the client's.
        _buffer.removeAt(0);
        if (!_exportSent) {
          _exportSent = true;
          _reply([2, ...publicExport]);
          _reply([1]);
        }
      } else if (command == 2) {
        if (_buffer.length < 1 + 64) return;
        clientExport = Uint8List.fromList(_buffer.sublist(1, 65));
        _buffer.removeRange(0, 65);
        await _maybeActivate();
      } else if (command == 3) {
        if (_buffer.length < 1 + 32) return;
        clientEphemeral = Uint8List.fromList(_buffer.sublist(1, 33));
        _buffer.removeRange(0, 33);
        await _maybeActivate();
      } else {
        throw StateError('unexpected plaintext command $command');
      }
    }
  }

  Future<void> _maybeActivate() async {
    if (clientExport == null || clientEphemeral == null || _activateSent) {
      return;
    }
    _activateSent = true;
    _reply([3, ...ephemeralPublic]);

    final shared = await refX25519(ephemeralPrivate, clientEphemeral!);
    final keys = refTransportKeys(
      sharedSecret: shared,
      verifyKeyA: clientExport!.sublist(0, 32),
      verifyKeyB: verifyKey,
    );
    sharedSecret = shared;
    clientKey = keys.clientKey;
    serverKey = keys.serverKey;
    // Like the real node: the first encrypted frame is a PING.
    if (sendInitialPing) await sendEncrypted([5]);
    keysReady.complete();
  }

  /// Splits [_buffer] into frames and opens each with the reference.
  Future<void> _consumeFrames() async {
    while (_buffer.length >= 4) {
      final length = ByteData.sublistView(
        Uint8List.fromList(_buffer.sublist(0, 4)),
      ).getUint32(0);
      if (_buffer.length < 4 + length) return;
      final raw = Uint8List.fromList(_buffer.sublist(0, 4 + length));
      _buffer.removeRange(0, 4 + length);
      final plaintext = await refGcmOpen(
        key: clientKey!,
        nonce: raw.sublist(4, 16),
        ciphertextWithTag: raw.sublist(16),
      );
      clientFrames.add(
        ClientFrame(raw: raw, counter: _clientCounter++, plaintext: plaintext),
      );
      clientPlainCommandBytes.addAll(plaintext);
      _parseCommands();
    }
  }

  void _parseCommands() {
    final b = clientPlainCommandBytes;
    while (b.isNotEmpty) {
      final command = b[0];
      if (!_framedCommands.contains(command)) {
        clientSingleByteCommands.add(command);
        b.removeAt(0);
        continue;
      }
      if (b.length < 5) return;
      final length = ByteData.sublistView(
        Uint8List.fromList(b.sublist(1, 5)),
      ).getUint32(0);
      if (b.length < 5 + length) return;
      final parsed = ClientCommand(
        command,
        Uint8List.fromList(b.sublist(5, 5 + length)),
      );
      b.removeRange(0, 5 + length);
      clientCommands.add(parsed);
      onCommand?.call(parsed);
    }
  }

  @override
  Future<void> get done => Completer<void>().future;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return _incoming.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  bool setOption(SocketOption option, bool enabled) => true;

  @override
  void destroy() {
    _incoming.close();
  }

  @override
  Future<void> close() async {
    await _incoming.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Polls [condition] until it holds; fails the calling test after [timeout].
Future<void> eventually(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 10),
  String what = 'condition',
}) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > timeout) {
      throw StateError('$what not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
