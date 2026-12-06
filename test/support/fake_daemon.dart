import 'dart:async';
import 'dart:io';

import 'package:grpc/grpc.dart';
import 'package:haveno_dart_client/haveno_dart_client.dart';
import 'package:protobuf/protobuf.dart';

/// A recorded incoming RPC.
class RecordedCall {
  RecordedCall(this.path, this.metadata, this.request);

  final String path;
  final Map<String, String>? metadata;
  final GeneratedMessage request;

  @override
  String toString() => '$path($request)';
}

/// One dynamically registered gRPC method.
class _RegisteredMethod {
  _RegisteredMethod(this.service, this.name, this.requestFactory,
      this.responseFactory, this.handler, this.streaming);

  final String service;
  final String name;
  final GeneratedMessage Function(List<int>) requestFactory;
  final GeneratedMessage Function() responseFactory;
  final Object Function(ServiceCall call, GeneratedMessage request) handler;
  final bool streaming;
}

/// A [Service] whose methods are registered at runtime by tests.
class _GenericService extends Service {
  _GenericService(this._serviceName);

  final String _serviceName;
  final Map<String, _RegisteredMethod> methods = <String, _RegisteredMethod>{};

  @override
  String get $name => _serviceName;

  void addMethod(_RegisteredMethod method) {
    methods[method.name] = method;
    if (method.streaming) {
      $addMethod(
        ServiceMethod<GeneratedMessage, GeneratedMessage>(
          method.name,
          (ServiceCall call, Future<GeneratedMessage> request) async* {
            final req = await request;
            yield* method.handler(call, req) as Stream<GeneratedMessage>;
          },
          false,
          true,
          method.requestFactory,
          (GeneratedMessage response) => response.writeToBuffer(),
        ),
      );
    } else {
      $addMethod(
        ServiceMethod<GeneratedMessage, GeneratedMessage>(
          method.name,
          (ServiceCall call, Future<GeneratedMessage> request) async {
            final req = await request;
            return await (method.handler(call, req)
                as FutureOr<GeneratedMessage>);
          },
          false,
          false,
          method.requestFactory,
          (GeneratedMessage response) => response.writeToBuffer(),
        ),
      );
    }
  }
}

/// In-process fake Haveno daemon for tests.
///
/// Starts a real gRPC server on loopback, so the client exercises the complete
/// generated stubs, framing, metadata and status handling without a Haveno
/// binary or network access.
class FakeDaemon {
  FakeDaemon._();

  static const List<String> serviceNames = <String>[
    'Help',
    'GetVersion',
    'Account',
    'Disputes',
    'DisputeAgents',
    'Notifications',
    'XmrConnections',
    'XmrNode',
    'Offers',
    'PaymentAccounts',
    'Price',
    'GetTradeStatistics',
    'ShutdownServer',
    'Trades',
    'Wallets',
  ];

  final Map<String, _GenericService> _services = <String, _GenericService>{};
  final List<RecordedCall> calls = <RecordedCall>[];
  late final Server _server;
  late final int port;

  static Future<FakeDaemon> start({int port = 0}) async {
    final daemon = FakeDaemon._();
    for (final name in serviceNames) {
      daemon._services[name] = _GenericService('io.haveno.protobuffer.$name');
    }
    daemon._server = Server.create(services: daemon._services.values.toList());
    await daemon._server
        .serve(address: InternetAddress.loopbackIPv4, port: port);
    daemon.port = daemon._server.port!;
    return daemon;
  }

  String get url => 'http://127.0.0.1:$port';

  /// Registers a unary RPC.
  void unary<Q extends GeneratedMessage, R extends GeneratedMessage>({
    required String service,
    required String method,
    required Q Function(List<int>) request,
    required R Function() response,
    required FutureOr<R> Function(ServiceCall call, Q request) handler,
  }) {
    final registered = _RegisteredMethod(
      service,
      method,
      request,
      response,
      (call, message) async {
        calls.add(RecordedCall(
          '/io.haveno.protobuffer.$service/$method',
          call.clientMetadata,
          message,
        ));
        return await handler(call, message as Q);
      },
      false,
    );
    _services[service]!.addMethod(registered);
  }

  /// Registers a server-streaming RPC.
  void streaming<Q extends GeneratedMessage, R extends GeneratedMessage>({
    required String service,
    required String method,
    required Q Function(List<int>) request,
    required R Function() response,
    required Stream<R> Function(ServiceCall call, Q request) handler,
  }) {
    final registered = _RegisteredMethod(
      service,
      method,
      request,
      response,
      (call, message) {
        calls.add(RecordedCall(
          '/io.haveno.protobuffer.$service/$method',
          call.clientMetadata,
          message,
        ));
        return handler(call, message as Q);
      },
      true,
    );
    _services[service]!.addMethod(registered);
  }

  /// Wraps a handler so every call is recorded with its metadata.
  /// Calls recorded for a path suffix, e.g. `GetVersion`.
  List<RecordedCall> callsFor(String suffix) =>
      calls.where((call) => call.path.endsWith('/$suffix')).toList();

  /// The last call recorded for a path suffix.
  RecordedCall lastCall(String suffix) => callsFor(suffix).last;

  Future<void> stop() => _server.shutdown();
}

/// Convenience client factory for a [FakeDaemon].
HavenoClient clientFor(
  FakeDaemon daemon, {
  String password = 'secret',
  Duration? callTimeout,
  Duration notificationRegistrationDelay = Duration.zero,
  Duration notificationKeepAlivePeriod = const Duration(milliseconds: 50),
  Duration notificationReconnectDelay = const Duration(milliseconds: 50),
}) {
  return HavenoClient(
    daemon.url,
    password,
    callTimeout: callTimeout,
    notificationRegistrationDelay: notificationRegistrationDelay,
    notificationKeepAlivePeriod: notificationKeepAlivePeriod,
    notificationReconnectDelay: notificationReconnectDelay,
  );
}
