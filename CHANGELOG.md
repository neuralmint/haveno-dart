# Changelog

## 0.1.0

- Initial Dart port of the `haveno-ts` public client API.
- Native gRPC transport with password metadata, call timeouts and channel reuse.
- Typed protobuf models generated from the official Haveno `pb.proto`/`grpc.proto`.
- Account, wallet, Monero connection, node, price, payment account, offer, trade,
  dispute and notification APIs.
- Notification listeners with keep-alive, automatic reconnect and cleanup.
- Tests against an in-process gRPC server, including malformed responses,
  timeouts, transport failures and reconnects.
