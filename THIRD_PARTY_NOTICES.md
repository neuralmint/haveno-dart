# Third-party notices

## haveno-ts — Apache-2.0

The public API surface and client behavior are ported from
[haveno-dex/haveno-ts](https://github.com/haveno-dex/haveno-ts) at commit
`9f630e93323cceb1ccb99e51f97cac1231ad88b0`, which is Apache-2.0 licensed.
The port's own Dart code is Apache-2.0; see `LICENSE`.

## Haveno protobuf definitions — AGPL-3.0

`tool/proto/pb.proto` and `tool/proto/grpc.proto` are copied from
[haveno-dex/haveno](https://github.com/haveno-dex/haveno) at commit
`9ed58ed1f17a91d2d59ab12849c1c9def6aadb14` and remain AGPL-3.0. A copy of that
license is in `tool/proto/LICENSE`.

The generated Dart bindings in `lib/src/protobuf/` are derived from those
definitions and are distributed under AGPL-3.0. They are interface code used to
interoperate with the Haveno daemon; the rest of this package remains
Apache-2.0.
