/// Strict reading and canonical writing of the identity, policy and handshake
/// messages of `crypto.proto`. Imports only the Dart SDK and `api/`.
library;

export 'messages.dart';
export 'wire_reader.dart' show MalformedCryptoMessageException;
