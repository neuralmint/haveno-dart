/// Error thrown by the Haveno client.
///
/// Mirrors `HavenoError` from haveno-ts: a human readable [message] plus an
/// optional gRPC status [code].
class HavenoError implements Exception {
  HavenoError(this.message, [this.code]);

  /// Human readable error message.
  final String message;

  /// Optional gRPC status code, when the error originated from the transport.
  final int? code;

  @override
  String toString() =>
      code == null ? 'HavenoError: $message' : 'HavenoError($code): $message';
}
