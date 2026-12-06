# STATUS — Bounty #166: Port the Haveno API library from TypeScript to Dart

## Bounty metadata (confirmed)

Source: `https://xmr.rugward.com/api/v1/bounties` mirror of the 2026-12-05 board
snapshot (bounties.monero.social was unreachable; 443 connection refused).

| Field | Value |
| --- | --- |
| Number | 166 |
| Title | Port the Haveno API library from typescript to dart |
| Amount | 1.0 XMR |
| State | open |
| Created | 2024-12-14T19:31:19.866Z |
| Comments | 44 |
| Votes | 5 |

## Requirements found

### Original bounty post

The live board was down. The latest Wayback snapshot (2026-07-11) renders the
post through JavaScript, but search-engine text and the Monero Observer article
recover the description:

> Port the library found below to Dart.
> github.com/haveno-dex/haveno-ts

Monero Observer (2024-12-15) explicitly states: "No specific details
(requirements/deliverables) were provided for this bounty."

### Community/maintainer discussion

Because the post has no formal acceptance criteria, the following public
discussion was used to infer scope:

- GitHub issue
  [#435](https://github.com/haveno-dex/haveno-ts/issues/435) "Clarify scope and
  acceptance criteria for Dart port bounty" proposed: a Dart package equivalent
  to the core `haveno-ts` client API, Dart gRPC/protobuf bindings for the Haveno
  daemon API, typed client flows (connect, balances, payment accounts, offers,
  take offer, disconnect), focused tests, README/setup instructions.
- Commenter Surbhu200 (2026-10-17) reported an implementation with full
  public-API parity, 87/87 methods checked by a parity script, native gRPC,
  generated bindings from official protos, `dart analyze` clean, `dart test`
  10/10, and a live daemon v1.11.0 smoke test. This indicates that full parity
  is the community's working interpretation.
- No maintainer ACK from `@woodser` appears in the fetched issue comments.

### Inferred acceptance criteria used for this implementation

1. Equivalent public `HavenoClient` API surface to `haveno-ts` (all public
   methods, not only README flows).
2. Equivalent models and protobuf serialization.
3. Equivalent request/response types and error handling.
4. Equivalent client lifecycle/transport: daemon connection, API password as
   metadata, notification stream with keep-alives, disconnect/shutdown, process
   start/stop.
5. Idiomatic Dart: null safety, typed models, `Future`/`Stream`, package layout,
   `pubspec.yaml`, `analysis_options.yaml`, exports.
6. Tests covering normal flows and edge cases (malformed responses, transport
   errors, reconnects, timeouts).
7. Usage documentation / README.

## Sources

| Source | URL | Accessed |
| --- | --- | --- |
| Bounty metadata mirror | https://xmr.rugward.com/api/v1/bounties | 2026-12-06 |
| Bounty post (Wayback, latest snapshot) | https://web.archive.org/web/20260711151920/https://bounties.monero.social/posts/166/1-000m-port-the-haveno-api-library-from-typescript-to-dart | 2026-12-06 |
| Monero Observer announcement | https://monero.observer/anon1337-proposes-bounty-haveno-typescript-library-dart-port | 2026-12-06 |
| GitHub issue #435 + comments | https://github.com/haveno-dex/haveno-ts/issues/435 | 2026-12-06 |
| haveno-ts source | https://github.com/haveno-dex/haveno-ts (clone at commit `9f630e93323cceb1ccb99e51f97cac1231ad88b0`, 2026-12-05) | 2026-12-06 |
| Official Haveno protos | https://github.com/haveno-dex/haveno/tree/master/proto/src/main/proto (commit `9ed58ed1f17a91d2d59ab12849c1c9def6aadb14`) | 2026-12-06 |
| pub.dev name check | https://pub.dev/api/packages/{haveno_dart,haveno_dart_client} | 2026-12-06 |

Raw research captures are in `research/` (excluded from the published package).

## Implementation

- Language/SDK: Dart 3.14.2 (downloaded locally to
  `/mnt/ext4_drive/bounty/xmr/haveno-dart/.tooling/dart-sdk`; not part of the package).
- Package: `haveno_dart_client` version `0.1.0`.
- Public entrypoint: `lib/haveno_dart_client.dart`.
- Client: `lib/src/haveno_client.dart`, 88 `haveno-ts` public methods plus a
  documented Dart-only `close()` for channel shutdown.
- Transport: `package:grpc` native HTTP/2; one shared `ClientChannel`; API
  password supplied as `password` metadata for every service stub; optional
  per-call timeout; channel reconnect handled by `package:grpc`.
- Models: generated from official `pb.proto` + `grpc.proto` with `protoc` 36.1
  and `protoc_plugin` 25.1.0, `protobuf` runtime 6.1.0.
- Errors: `HavenoError(message, code)`; gRPC errors mapped with status code;
  `getPrice` returns `null` for "not found"/"not available"; missing nested
  reply objects raise `HavenoError`.
- Notifications: single shared server stream, listener add/remove, keep-alive
  `TaskLooper`, reconnect on stream error with a configurable delay, cleanup on
  `disconnect`/`close`.
- Utilities: `HavenoUtils` XMR/atomic conversion, percentage/multiply helpers,
  payment form helpers, logging; `TaskLooper` fixed-period async loop.
- Extras: `PostOfferConfig`, `EditOfferConfig`, `example/main.dart`,
  `tool/generate_protos.sh`, pinned protos, `CHANGELOG.md`.

### Method parity detail

`test/api_surface_test.dart` contains the list of all 88 public methods recovered
from `src/HavenoClient.ts` and uses `dart:mirrors` to assert none are missing.
The only public addition is `close()`.

## Test evidence

All commands run from `/mnt/ext4_drive/bounty/xmr/haveno-dart` with

```sh
export PATH=/mnt/ext4_drive/bounty/xmr/haveno-dart/.tooling/dart-sdk/bin:$PATH
```

### Analyzer / formatter (`test-results/analyze.txt`)

```
$ dart --version
Dart SDK version: 3.14.2 (stable) (Tue Dec 1 00:07:37 2026 -0800) on "linux_x64"

$ dart analyze
Analyzing haveno-dart...
No issues found!

$ dart format --output=none --set-exit-if-changed ...
Formatted 18 files (0 changed) in 0.06 seconds.
```

### Tests (`test-results/test.txt`)

```
$ dart test
...
00:02 +102: All tests passed!
```

102 tests, 0 failures. Suite was run three consecutive times to check stability
(`All tests passed!` each time).

Test files:

| File | Coverage |
| --- | --- |
| `test/api_surface_test.dart` | 88-method parity contract; protobuf round-trip; malformed buffer rejection |
| `test/client_account_test.dart` | construction/URL validation, version, account state, create/open with seeds and restore points, restore-point validation, notifications-driven app init, backup streaming, restore chunking |
| `test/client_monero_test.dart` | Monero connections (URL/struct/null), connection checks/ranking/auto-switch, Monero connectivity semantics, local node, dispute-agent registration, wallet heights/balances, seed/address/subaddress, tx lookup/create/sweep/relay |
| `test/client_market_test.dart` | prices, price-not-found null semantics, market depth, payment method caching/filtering, accounts, account forms and validation, fiat/crypto account creation, offer listing/posting/editing/activation/removal, trade statistics |
| `test/client_trading_test.dart` | trade lookup, categories, take-offer success/failure mapping, payment confirmations, cancellation, chat, disputes, dispute resolution, attachments, gRPC error mapping, unavailable daemon, call timeout |
| `test/notifications_test.dart` | delivery to multiple listeners, add/remove, keep-alives, reconnect after stream error, disconnect cleanup, idempotent close |
| `test/process_test.dart` | process start/metadata parsing, missing API password, daemon startup errors, early exit, missing binary, shutdown fallback |
| `test/reconnect_test.dart` | daemon restart on the same port and channel reconnection |
| `test/haveno_utils_test.dart` | XMR/atomic conversions and rounding, division/multiply, percentage/abs/max, payment form helpers, logging, `TaskLooper` start/stop/repeat/fixed-period |
| `test/support/fake_daemon.dart` | in-process gRPC server with dynamically registered unary/streaming RPCs and request/metadata recording |

The upstream `HavenoClient.test.ts` is a live-daemon integration suite that boots
Haveno, Monero and a local network. It is not portable as a unit test suite
without those binaries. This port replaces it with deterministic in-process gRPC
integration tests that exercise the same client operations, request construction,
metadata, streaming, status mapping and lifecycle logic. A live-daemon smoke test
is listed as optional remaining parent work.

### Package validation (`test-results/publish-dry-run.txt`)

```
$ dart pub publish --dry-run
...
Total compressed archive size: 302 KB.
Package has 0 warnings.
```

## Assumptions

1. **Full public-API parity** is the acceptance bar, not only the README sample.
   The post says "Port the library", and the public issue discussion describes a
   full client port.
2. **Native gRPC over HTTP/2 is the correct Dart transport.** `grpc-web` exists
   because of browser limitations; native Dart/Flutter should use the daemon's
   gRPC port directly. This matches the approach described in issue #435
   comments. Browser support is explicitly out of scope.
3. **No live daemon was available.** Tests use a real in-process gRPC server
   exercising the generated stubs end-to-end. This validates framing, metadata,
   status codes, streaming and serialization without a Haveno binary. A live
   daemon smoke test remains optional evidence for the parent.
4. **Package rename.** `haveno_dart` is already published on pub.dev by another
   author (HTTP 200 on 2026-12-06), so the package is named
   `haveno_dart_client` (HTTP 404, available). It has not been published, per
   instructions.
5. **No public repository URL yet.** `pubspec.yaml` uses
   `homepage: https://haveno.exchange`; the parent should add a `repository:`
   URL after pushing.
6. **No funds, no mainnet, no live API keys.** Nothing in this implementation
   submits transactions; it only calls daemon methods if invoked by a user.
7. **Bounty comments are partially unrecoverable.** The 44 bounty comments were
   not available because the board is down and Wayback only captured the SPA
   shell. The GitHub issue comments were used as the closest public record.

## Blockers

- `bounties.monero.social` is down (443 connection refused), so the original 44
  comments and any maintainer acceptance statement could not be read.
- No maintainer/public ACK was found for the Dart port in the fetched data.
  Issue #435 asks for one; the bounty policy for established projects may
  require it.
- No public artifact URL exists yet (repository not created/pushed).
- No Haveno daemon binary is installed here, so a live smoke test was not run.

## Remaining work (for the parent)

1. Create/push a public repository (e.g. `haveno-dart`) and update
   `pubspec.yaml` `repository`/`issue_tracker`.
2. Optionally run `dart pub publish` after the repository is public and the
   package name is reserved.
3. Optional: run a smoke test against a local/testnet Haveno daemon
   (`dart run example/main.dart`) and attach the transcript.
4. Post the claim on Monero Bounties referencing the repository, commit, test
   evidence and `SUBMISSION.md`.
5. Request maintainer ACK in issue #435 if required by bounty policy.

## Do-not-do compliance

- Did not claim or submit the bounty.
- Did not post publicly.
- Did not spend funds or use live API keys.
- Did not deploy to production.
- Did not touch other agents' directories or wallet files.
