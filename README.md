# haveno_dart_client

An unofficial, idiomatic Dart client for the [Haveno](https://haveno.exchange)
decentralized exchange daemon API.

This package is a port of the public client API of
[`haveno-ts`](https://github.com/haveno-dex/haveno-ts). It keeps the same
operations and semantics while using native Dart types, null safety, `Future` /
`Stream` based APIs, and gRPC over HTTP/2 instead of browser grpc-web.

```dart
import 'package:haveno_dart_client/haveno_dart_client.dart';

final client = HavenoClient('http://localhost:8080', 'apitest');

final version = await client.getVersion();
final balances = await client.getBalances();
final accounts = await client.getPaymentAccounts();
final offers = await client.getOffers('USD');
final trade = await client.takeOffer(offers.first.id, accounts.first.id);

await client.disconnect();
await client.close();
```

## Features

- **Complete client surface.** All 88 public methods of `haveno-ts`
  `HavenoClient` are implemented: account lifecycle, wallet, Monero connections,
  local Monero node, prices, payment accounts and forms, offers, trades,
  disputes, trade statistics, process control and push notifications.
- **Wire-compatible models.** Typed protobuf classes are generated from the
  official Haveno `pb.proto` and `grpc.proto`, so serialization matches the
  daemon exactly. Models are exported from the package.
- **Native gRPC transport.** Uses `package:grpc` over HTTP/2, the right choice
  for Flutter mobile/desktop. The API password is sent as `password` metadata on
  every call. The underlying channel is shared across all service stubs.
- **Typed errors.** Daemon failures surface as `HavenoError` with the gRPC status
  code and message. `getPrice` maps "not found"/"not available" to `null`, as in
  the TypeScript client.
- **Notifications.** Server-streamed notifications with listener
  add/remove, periodic keep-alives, automatic reconnect, and clean shutdown.
- **Timeouts and reconnects.** Optional per-call timeout; the channel reconnects
  automatically after transport failures.
- **Tested.** 102 tests run against an in-process gRPC server, including
  malformed responses, transport errors, timeouts, stream reconnects, request
  field mapping, notification keep-alives, and process lifecycle.

## Installation

```yaml
dependencies:
  haveno_dart_client: ^0.1.0
```

The package requires Dart 3.3 or newer. It targets native Dart/Flutter platforms
(Android, iOS, Linux, macOS, Windows). Browser support would require a
gRPC-web transport, which this package does not currently provide.

## Quick start

Start a Haveno daemon with the API enabled:

```sh
haveno-daemon --apiPort=8080 --apiPassword=apitest
```

Then:

```dart
import 'package:haveno_dart_client/haveno_dart_client.dart';

Future<void> main() async {
  final client = HavenoClient('http://localhost:8080', 'apitest');
  try {
    print(await client.getVersion());
    if (await client.isAccountOpen()) {
      final balances = await client.getBalances();
      print(HavenoUtils.atomicUnitsToXmr(balances.availableBalance));
    }
  } on HavenoError catch (error) {
    print('Daemon error ${error.code}: ${error.message}');
  } finally {
    await client.disconnect();
    await client.close();
  }
}
```

See [`example/main.dart`](example/main.dart) for a runnable example.

## API mapping

The Dart API mirrors `src/HavenoClient.ts`. A few Dart-specific adjustments are
intentional:

| haveno-ts | haveno_dart_client | Why |
| --- | --- | --- |
| `new HavenoClient(url, password)` | `HavenoClient(url, password)` | Dart constructors |
| `PostOfferConfig` / `EditOfferConfig` interfaces | `PostOfferConfig` / `EditOfferConfig` classes | Typed, null-safe configuration |
| `bigint` | `BigInt` | Dart arbitrary-precision integer |
| `getMyOffers(assetCode?, direction?)` | `getMyOffers({assetCode, direction})` | Named optional arguments |
| `takeOffer(id, account, amount?, challenge?)` | `takeOffer(id, account, {amount, challenge})` | Named optional arguments |
| `createAccount(password, seed?, height?, date?)` | `createAccount(password, {seed, restoreHeight, restoreDate})` | Named optional arguments |
| `createCryptoPaymentAccount(name, asset, address, instant?)` | `createCryptoPaymentAccount(name, asset, address, {instant})` | Named optional arguments |
| `restoreXmrWalletFromSeed(seed, height?, date?)` | `restoreXmrWalletFromSeed(seed, {restoreHeight, restoreDate})` | Named optional arguments |
| `setMoneroConnection(connection?)` | `setMoneroConnection([Object? connection])` | Accepts `String` or `UrlConnection`; no union types in Dart |
| `backupAccount(stream)` | `backupAccount(StreamSink<List<int>>)` | Typed byte stream |
| `getPrice()` returns `undefined` | `getPrice()` returns `null` | Null safety |
| n/a | `close()` | Explicitly shut down the owned gRPC channel |

All generated message classes from `pb.proto` and `grpc.proto` are exported, so
request and response data can be inspected without casts.

### Null and absence semantics

- Optional proto fields are exposed with their generated `hasX()` helpers where
  presence matters.
- Methods that the TypeScript client returns `undefined` from return `null`.
- Empty or missing nested replies (for example, a trade without a `trade` field)
  raise `HavenoError` instead of a null dereference.

## Errors

```dart
try {
  await client.getTrade('missing');
} on HavenoError catch (e) {
  print(e.message); // daemon message
  print(e.code);    // gRPC status code (int), when available
}
```

`HavenoError` is thrown for validation failures, local transport failures, and
daemon gRPC errors. gRPC status codes follow the standard `StatusCode` values
from `package:grpc`.

## Notifications

```dart
void listener(NotificationMessage notification) {
  print('${notification.type.name}: ${notification.title}');
}

await client.addNotificationListener(listener);
// ...
await client.removeNotificationListener(listener);
```

The client registers a single server stream regardless of how many listeners are
attached, sends keep-alives on a configurable period, reconnects if the stream
drops, and cancels the stream when the last listener is removed or the client is
closed.

## Package layout

```
lib/
  haveno_dart_client.dart   # public exports
  src/
    haveno_client.dart      # HavenoClient
    haveno_error.dart       # HavenoError
    haveno_utils.dart       # HavenoUtils (XMR units, forms, logging)
    task_looper.dart        # TaskLooper (fixed-period async loop)
    config.dart             # PostOfferConfig, EditOfferConfig
    protobuf/               # generated from the official Haveno protos
example/main.dart           # runnable usage example
test/                       # unit and in-process gRPC integration tests
tool/
  generate_protos.sh        # reproducible code generation
  proto/                    # pinned copies of the official protos
```

## Development

This package was developed against Dart 3.14.2. Dependencies are declared in
`pubspec.yaml`; `dart pub get` resolves them.

```sh
dart pub get
dart analyze
dart test
```

The test suite starts real gRPC servers on loopback with dynamically registered
methods. No Haveno daemon, Monero node, network access, or funds are needed.

To regenerate the bindings from the pinned protos:

```sh
dart pub global activate protoc_plugin 25.1.0
export PATH="$PATH:$HOME/.pub-cache/bin"
./tool/generate_protos.sh
```

Generated with `protoc` 36.1 and `protoc_plugin` 25.1.0, using the official
`proto/src/main/proto/{pb,grpc}.proto` at Haveno commit
`9ed58ed1f17a91d2d59ab12849c1c9def6aadb14` (2026-12-05). Proto SHA-256:

```
827a564a16d150800984673bc3c8521c3bcaf79218449e1015a2aa29d70a69ed  grpc.proto
04add7b365748a40bea1f7db5878ec6a0b2638f3803d7473d9e01761578805ff  pb.proto
```

## Acceptance criteria mapping

The original bounty post asks only to "port the library found below to Dart"
(haveno-ts). The inferred, defensible acceptance criteria and their
implementations are:

| Criterion | Implementation | Evidence |
| --- | --- | --- |
| Equivalent public API surface | All 88 `HavenoClient` methods, plus documented `close()` | `test/api_surface_test.dart` |
| Equivalent models and serialization | Protobuf bindings generated from the official Haveno protos; all message types exported | `lib/src/protobuf/`, round-trip tests in `test/api_surface_test.dart` |
| Equivalent request/response types | Generated request/response classes used directly in method signatures | `lib/src/haveno_client.dart`, request-mapping tests |
| Equivalent error handling | `HavenoError` with message + gRPC code; `getPrice` null semantics; missing nested replies raise errors | `test/client_trading_test.dart`, `test/client_market_test.dart` |
| Client lifecycle and transport | Native gRPC channel, password metadata, notification stream/keep-alive/reconnect, process start/stop, `disconnect`/`close`/`shutdownServer` | `test/client_account_test.dart`, `test/notifications_test.dart`, `test/process_test.dart`, `test/reconnect_test.dart` |
| Idiomatic Dart | Null safety, typed models, `Future`/`Stream`, named optionals, package layout, `pubspec.yaml`, `analysis_options.yaml`, exports | `dart analyze` is clean; `dart pub publish --dry-run` validates layout |
| Tests, including edge cases | 102 tests: account, wallet, connections, prices, payments, offers, trades, disputes, notifications, reconnects, timeouts, malformed buffers, process failures | `dart test` |

## Security notes

- The API password is transmitted as gRPC metadata. Use TLS (`https://`) or a
  local/Tor-protected connection; do not expose the daemon API port publicly.
- This package does not manage keys, sign transactions, or hold funds. It only
  calls the daemon API.
- `HavenoUtils.xmrToAtomicUnits` and related helpers round half up and are not a
  substitute for server-side amount validation.

## License

The port's own Dart code is Apache License 2.0. See [LICENSE](LICENSE).

The `.proto` sources in `tool/proto/` are from the Haveno project and remain
AGPL-3.0 (see `tool/proto/LICENSE`). The generated bindings in
`lib/src/protobuf/` are derived from them and are AGPL-3.0. The API shape is
ported from `haveno-ts` (Apache-2.0). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
