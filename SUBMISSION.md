# SUBMISSION — Bounty #166

> Draft only. Not submitted, not posted, not claimed. The parent should replace
> the repository link placeholder after pushing the artifact.

## Artifact

- Source (local): `/mnt/ext4_drive/bounty/xmr/haveno-dart`
- Public repository: `https://github.com/neuralmint/haveno-dart` (branch `main`)
- Package name: `haveno_dart_client` 0.1.0
- Entry point: `package:haveno_dart_client/haveno_dart_client.dart`
- Commit: `3a71ab6388a60bf0dd9c63cd10a8484cb2786871`
- Evidence: `STATUS.md`, `test-results/`, `README.md`

## Suggested claim message

```markdown
## Bounty #166 — Dart port of haveno-ts

I have completed a full Dart port of the public `haveno-ts` client API.

**Repository:** https://github.com/neuralmint/haveno-dart
**Package:** `haveno_dart_client` 0.1.0
**Base source:** haveno-ts @ 9f630e93323cceb1ccb99e51f97cac1231ad88b0
**Bindings:** official Haveno `pb.proto` / `grpc.proto` @ 9ed58ed1f17a91d2d59ab12849c1c9def6aadb14

### What is implemented

- Full public-API parity: all 88 public `HavenoClient` methods from
  `src/HavenoClient.ts`, plus a documented Dart-only `close()` for gRPC channel
  shutdown. Parity is machine-checked in `test/api_surface_test.dart`.
- Typed protobuf models generated from the official Haveno protos, with all
  message/enum types exported to consumers.
- Native gRPC over HTTP/2 (`package:grpc`), with the API password sent as call
  metadata on every request.
- Account lifecycle, wallet, Monero connection management, local Monero node,
  prices, payment accounts and forms, offers, trades, disputes, trade statistics,
  process start/stop, notifications with keep-alives and reconnect, and
  `shutdownServer`.
- `HavenoError` with message + gRPC status code; `getPrice` returns `null` for
  not-found/not-available; missing required nested replies raise descriptive
  errors.
- Idiomatic Dart: null safety, typed models, `Future`/`Stream`, named optional
  arguments, package layout, `pubspec.yaml`, `analysis_options.yaml`, exports,
  example and code-generation script.

### Verification

- `dart analyze`: no issues found (Dart 3.14.2).
- `dart test`: 102 tests, all passing. Three consecutive full runs passed.
- `dart pub publish --dry-run`: 0 warnings.
- Tests run against real in-process gRPC servers and cover request mapping,
  malformed responses, transport errors, timeouts, stream reconnects, daemon
  restart reconnection, notification keep-alives and process failures.

Commands:

```sh
dart pub get
dart analyze
dart test
dart pub publish --dry-run
```

### Notes

- The original bounty post has no formal acceptance criteria; the port targets
  full public-API parity, consistent with the scope discussion in
  haveno-dex/haveno-ts#435.
- `haveno_dart` is already taken on pub.dev by another author, so the package is
  named `haveno_dart_client` (available as of 2026-12-06). It has not been
  published yet.
- No live daemon was available in the development environment; transport and
  protocol behavior are verified with an in-process gRPC server. No funds,
  mainnet, or production deployment were used.
- Licensing: the port's Dart code is Apache-2.0 (matching `haveno-ts`). The
  `.proto` files under `tool/proto/` come from Haveno and remain AGPL-3.0; the
  generated bindings derived from them are AGPL-3.0. See
  `THIRD_PARTY_NOTICES.md` and `tool/proto/LICENSE`.
- Optional live smoke test: `dart run example/main.dart` against a local/testnet
  daemon.
```

## Acceptance-criteria evidence

| Bounty expectation | Evidence |
| --- | --- |
| Port the `haveno-ts` library | All 88 public methods; `test/api_surface_test.dart` parity check; `STATUS.md` method list |
| Models / serialization | Generated `lib/src/protobuf/*` from official protos; round-trip and malformed-buffer tests |
| Request/response types | Generated request/response classes in `lib/src/haveno_client.dart`; per-method request assertions in `test/client_*` |
| Error handling | `HavenoError` with gRPC code; `test/client_trading_test.dart` error/timeout/unavailable tests; `getPrice` null semantics in `test/client_market_test.dart` |
| Client lifecycle/transport | Channel creation/shutdown, metadata, `startProcess`/`shutdownServer`, notifications, reconnects in `test/client_account_test.dart`, `test/process_test.dart`, `test/notifications_test.dart`, `test/reconnect_test.dart` |
| Idiomatic Dart | Null safety, typed APIs, package layout, `dart analyze` clean, `dart pub publish --dry-run` clean |
| Tests incl. edge cases | 102 tests in `test/`; `test-results/test.txt` |
| README / usage | `README.md`, `example/main.dart` |

## Suggested submission checklist

1. Create public repo and push this directory (include `lib/`, `test/`, `tool/`,
   `example/`, `pubspec.yaml`, `analysis_options.yaml`, `README.md`,
   `CHANGELOG.md`, `LICENSE`).
2. Replace `homepage` with the repo URL (and optionally `repository`).
3. Optionally tag a release/commit and update the claim message.
4. Run the four commands once on a clean checkout and attach output.
5. File the claim on the bounty post with the repository and evidence links.
6. Cross-link the claim in haveno-dex/haveno-ts#435 if a maintainer ACK is
   required.

## Verification matrix (quick)

```
dart --version   -> Dart SDK 3.14.2
dart analyze     -> No issues found!
dart test        -> 102 passed, 0 failed
dart pub publish --dry-run -> 0 warnings
```
