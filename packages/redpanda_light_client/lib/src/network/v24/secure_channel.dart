import 'dart:typed_data';

import '../../crypto/identity/identity.dart';
import 'frame_reader.dart';
import 'frame_type.dart';
import 'handshake_failure.dart';
import 'record_key.dart';

/// A traffic frame for the app.
typedef Received = ({Command24 command, Uint8List body});

/// The dialer's side of a link after its handshake: the two traffic keys and
/// who the node is. That the node has accepted this side shows only its first
/// traffic frame. After any failure the channel is closed and has erased its
/// keys. Java: `im.redpanda.transport.v24.EstablishedV24`.
final class SecureChannel {
  /// The registry name of the LINK suite.
  final String suiteName;

  /// Its number on the wire.
  final int suite;

  /// The verified bundle of the node, as authenticated by the handshake.
  final VerifiedBundle bundle;

  final int _tagLength;
  final RecordKey _send;
  final RecordKey _receive;
  bool _closed = false;
  int _skipped = 0;

  SecureChannel({
    required this.suiteName,
    required this.suite,
    required this.bundle,
    required this._tagLength,
    required this._send,
    required this._receive,
  });

  Fingerprint get fingerprint => bundle.fingerprint;

  bool get isClosed => _closed;

  /// The frames opened and discarded: of a type this build does not know or
  /// that a node does not send to a light client.
  int get skipped => _skipped;

  /// Whether a frame of this type may come: the predicate of the frame reader.
  bool accepts(int type) => !_closed && !HandshakeType.includes(type);

  int minimumLength(int type) => _tagLength;

  int maximumLength(int type) => Command24.receiveLimit(type);

  /// The whole frame of one command. The counter is taken when this is called,
  /// so frames go out in the order of the calls. A command a light client does
  /// not send, a body over its limit and a closed channel are a [StateError];
  /// a [HandshakeException] means that the key can seal nothing more.
  Future<Uint8List> seal(Command24 command, [List<int> body = const []]) async {
    if (_closed) throw StateError('the channel is closed');
    checkSendable(command, body.length);
    try {
      return await _send.seal(command.byte, body);
    } on RecordException {
      throw _fail(HandshakeFailure.recordFailed);
    }
  }

  /// Throws [StateError] unless a light client may send [command] with a body
  /// of [bodyLength] bytes.
  void checkSendable(Command24 command, int bodyLength) {
    if (!command.fromClient) {
      throw StateError('a light client does not send ${command.name}');
    }
    if (bodyLength + _tagLength > command.limit) {
      throw StateError('${command.name} body of $bodyLength bytes');
    }
  }

  /// Opens the next frame, in the order of the wire; null for one that is
  /// skipped. Throws [HandshakeException], and the channel is closed then.
  Future<Received?> open(Frame frame) async {
    if (!accepts(frame.type)) throw _fail(HandshakeFailure.unexpectedType);
    final Uint8List body;
    try {
      body = await _receive.open(frame.type, frame.body);
    } on RecordException {
      throw _fail(HandshakeFailure.recordFailed);
    }
    // close() came while the frame was opened.
    if (_closed) throw _fail(HandshakeFailure.recordFailed);
    final command = Command24.of(frame.type);
    if (command == null || !command.toClient) {
      _skipped++;
      return null;
    }
    if ((command == Command24.ping || command == Command24.pong) &&
        body.isNotEmpty) {
      throw _fail(HandshakeFailure.bodyNotEmpty);
    }
    return (command: command, body: body);
  }

  /// Erases both keys; nothing is sealed or opened afterwards.
  void close() {
    _closed = true;
    _send.erase();
    _receive.erase();
  }

  HandshakeException _fail(HandshakeFailure failure) {
    close();
    return HandshakeException(failure);
  }
}
