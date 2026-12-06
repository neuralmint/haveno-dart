import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';

import 'config.dart';
import 'haveno_error.dart';
import 'haveno_utils.dart';
import 'protobuf/grpc.pbgrpc.dart';
import 'protobuf/pb.pb.dart' as pb;
import 'task_looper.dart';

/// Haveno daemon client.
///
/// Dart port of `HavenoClient` from haveno-ts. The public method surface
/// matches the TypeScript client; the transport is native gRPC over HTTP/2
/// instead of grpc-web, which is the idiomatic choice for Dart and Flutter on
/// mobile and desktop.
class HavenoClient {
  /// Construct a client connected to a Haveno daemon.
  ///
  /// [url] is the daemon API endpoint, for example `http://localhost:8080`.
  /// [password] is the daemon API password, sent as gRPC metadata.
  ///
  /// An existing [channel] may be supplied, primarily for tests or for sharing
  /// a connection between clients. When omitted the client owns and closes its
  /// channel.
  HavenoClient(
    String url,
    String password, {
    ClientChannel? channel,
    List<ClientInterceptor>? interceptors,
    Duration? callTimeout,
    Duration notificationKeepAlivePeriod = const Duration(seconds: 60),
    Duration notificationRegistrationDelay = const Duration(seconds: 1),
    Duration notificationReconnectDelay = const Duration(seconds: 1),
    ChannelCredentials? credentials,
    Duration? connectTimeout,
    ClientKeepAliveOptions? keepAlive,
    String? userAgent,
  })  : _url = url,
        _notificationKeepAlivePeriod = notificationKeepAlivePeriod,
        _notificationRegistrationDelay = notificationRegistrationDelay,
        _notificationReconnectDelay = notificationReconnectDelay {
    if (url.isEmpty) throw HavenoError('Must provide URL of Haveno daemon');
    if (password.isEmpty) {
      throw HavenoError('Must provide password of Haveno daemon');
    }

    final uri = _parseUrl(url);
    _ownsChannel = channel == null;
    _channel = channel ??
        ClientChannel(
          uri.host,
          port: uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80),
          options: ChannelOptions(
            credentials: credentials ??
                (uri.scheme == 'https'
                    ? const ChannelCredentials.secure()
                    : const ChannelCredentials.insecure()),
            connectTimeout: connectTimeout,
            keepAlive: keepAlive ?? const ClientKeepAliveOptions(),
            userAgent: userAgent ?? 'haveno-dart',
          ),
        );

    final options = CallOptions(
      metadata: <String, String>{'password': password},
      timeout: callTimeout,
    );
    _getVersionClient = GetVersionClient(_channel,
        options: options, interceptors: interceptors);
    _accountClient =
        AccountClient(_channel, options: options, interceptors: interceptors);
    _xmrConnectionsClient = XmrConnectionsClient(_channel,
        options: options, interceptors: interceptors);
    _xmrNodeClient =
        XmrNodeClient(_channel, options: options, interceptors: interceptors);
    _disputeAgentsClient = DisputeAgentsClient(_channel,
        options: options, interceptors: interceptors);
    _disputesClient =
        DisputesClient(_channel, options: options, interceptors: interceptors);
    _walletsClient =
        WalletsClient(_channel, options: options, interceptors: interceptors);
    _priceClient =
        PriceClient(_channel, options: options, interceptors: interceptors);
    _paymentAccountsClient = PaymentAccountsClient(_channel,
        options: options, interceptors: interceptors);
    _offersClient =
        OffersClient(_channel, options: options, interceptors: interceptors);
    _tradesClient =
        TradesClient(_channel, options: options, interceptors: interceptors);
    _notificationsClient = NotificationsClient(_channel,
        options: options, interceptors: interceptors);
    _shutdownServerClient = ShutdownServerClient(_channel,
        options: options, interceptors: interceptors);
    _getTradeStatisticsClient = GetTradeStatisticsClient(_channel,
        options: options, interceptors: interceptors);
  }

  static const String _fullyInitializedMessage =
      'Application fully initialized';
  static const String _loginRequiredMessage = 'Interactive login required';

  final String _url;

  late final ClientChannel _channel;
  late final bool _ownsChannel;
  final Duration _notificationKeepAlivePeriod;
  final Duration _notificationRegistrationDelay;
  final Duration _notificationReconnectDelay;

  late final GetVersionClient _getVersionClient;
  late final AccountClient _accountClient;
  late final XmrConnectionsClient _xmrConnectionsClient;
  late final XmrNodeClient _xmrNodeClient;
  late final DisputeAgentsClient _disputeAgentsClient;
  late final DisputesClient _disputesClient;
  late final WalletsClient _walletsClient;
  late final PriceClient _priceClient;
  late final PaymentAccountsClient _paymentAccountsClient;
  late final OffersClient _offersClient;
  late final TradesClient _tradesClient;
  late final NotificationsClient _notificationsClient;
  late final ShutdownServerClient _shutdownServerClient;
  late final GetTradeStatisticsClient _getTradeStatisticsClient;

  Process? _process;
  bool _processLogging = false;
  int? _walletRpcPort;
  String? _appName;

  final List<void Function(NotificationMessage)> _notificationListeners =
      <void Function(NotificationMessage)>[];
  StreamSubscription<NotificationMessage>? _notificationStream;
  Timer? _notificationReconnectTimer;
  TaskLooper? _keepAliveLooper;
  bool _disposed = false;

  List<pb.PaymentMethod>? _paymentMethods;

  /// Whether this client owns the underlying gRPC channel.
  bool get ownsChannel => _ownsChannel;

  /// The underlying channel, exposed for connection state inspection.
  ClientChannel get channel => _channel;

  /// The current gRPC connection state stream.
  Stream<ConnectionState> get connectionStateChanges =>
      _channel.onConnectionStateChanged;

  // ------------------------------ LIFECYCLE --------------------------------

  /// Start a new Haveno process and return a client connected to it.
  ///
  /// [havenoPath] is the directory containing the Haveno binaries, [cmd] the
  /// command and arguments to start (which must include `--apiPassword`), and
  /// [url] the daemon API endpoint. When [enableLogging] is true process output
  /// is forwarded to stdout/stderr at log level 3.
  static Future<HavenoClient> startProcess(
    String havenoPath,
    List<String> cmd,
    String url,
    bool enableLogging,
  ) async {
    if (cmd.isEmpty) throw HavenoError('Must provide a command to start');
    HavenoUtils.log(2, 'Starting Haveno process: $cmd on proxy url: $url');
    final completer = Completer<HavenoClient>();
    final output = StringBuffer();
    var isStarted = false;
    HavenoClient? daemon;
    Process? child;

    void rejectStartup(Object error) {
      if (completer.isCompleted) return;
      completer.completeError(error);
    }

    try {
      child = await Process.start(
        cmd.first,
        cmd.sublist(1),
        workingDirectory: havenoPath,
        runInShell: Platform.isWindows,
      );
    } on ProcessException catch (e) {
      if (e.message.contains('No such file') || e.errorCode == 2) {
        throw HavenoError(
          "haveno-daemon does not exist at path '${cmd.first}'",
        );
      }
      rethrow;
    }

    void handleLine(String line) {
      if (enableLogging || (daemon?.processLogging ?? false)) {
        stdout.write(line);
      }
      output.writeln(line);

      if (daemon == null &&
          (line.contains(_fullyInitializedMessage) ||
              line.contains(_loginRequiredMessage))) {
        final passwordIdx = cmd.indexOf('--apiPassword');
        if (passwordIdx < 0 || passwordIdx + 1 >= cmd.length) {
          unawaited(_terminate(child));
          rejectStartup(
            HavenoError('Must provide API password to start Haveno daemon'),
          );
          return;
        }
        final password = cmd[passwordIdx + 1];
        daemon = HavenoClient(url, password);
        daemon!
          .._process = child
          .._processLogging = enableLogging;
        final appNameIdx = cmd.indexOf('--appName');
        if (appNameIdx >= 0 && appNameIdx + 1 < cmd.length) {
          daemon!._appName = cmd[appNameIdx + 1];
        }
        final walletRpcPortIdx = cmd.indexOf('--walletRpcBindPort');
        if (walletRpcPortIdx >= 0 && walletRpcPortIdx + 1 < cmd.length) {
          daemon!._walletRpcPort = int.tryParse(cmd[walletRpcPortIdx + 1]);
        }
        isStarted = true;
        if (!completer.isCompleted) completer.complete(daemon);
      }

      if (line.contains('[HavenoDaemonMain] ERROR') && !isStarted) {
        unawaited(_terminate(child));
        rejectStartup(HavenoError(line));
      }
    }

    final stdoutDone = child.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          handleLine,
          onError: (Object e) {
            if (!isStarted) rejectStartup(e);
          },
        )
        .asFuture<void>()
        .catchError((Object _) {});
    child.stderr.transform(utf8.decoder).listen((data) {
      if (enableLogging || (daemon?.processLogging ?? false)) {
        stderr.write(data);
      }
    });
    unawaited(child.exitCode.then((code) async {
      // Drain stdout first so a startup error line is not lost to the exit.
      await stdoutDone;
      if (!isStarted && !completer.isCompleted) {
        rejectStartup(
          HavenoError(
            'Haveno process terminated with exit code $code'
            '${output.isEmpty ? '' : ':\n\n$output'}',
          ),
        );
      }
    }));
    return completer.future;
  }

  static Future<void> _terminate(Process? process) async {
    if (process == null) return;
    try {
      process.kill();
      await process.exitCode.timeout(const Duration(seconds: 10));
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
    }
  }

  /// Get the process started by [startProcess], if any.
  Process? getProcess() => _process;

  /// Enable or disable logging of process output.
  void setProcessLogging(bool enabled) {
    if (_process == null) {
      throw HavenoError('haveno instance not created from new process');
    }
    _processLogging = enabled;
  }

  /// Whether process logging is enabled.
  bool get processLogging => _processLogging;

  /// Get the daemon URL.
  String getUrl() => _url;

  /// Get the wallet RPC port, if the daemon was started by this client.
  int? getWalletRpcPort() => _walletRpcPort;

  /// Get the Haveno application folder name, if known.
  String? getAppName() => _appName;

  /// Disconnect from the daemon: remove all notification listeners.
  Future<void> disconnect() async {
    while (_notificationListeners.isNotEmpty) {
      await removeNotificationListener(_notificationListeners.first);
    }
  }

  /// Close the client and shut down the underlying channel if it is owned.
  Future<void> close() async {
    if (_disposed) return;
    _disposed = true;
    _notificationReconnectTimer?.cancel();
    _stopKeepAlive();
    await _notificationStream?.cancel();
    _notificationStream = null;
    if (_ownsChannel) await _channel.shutdown();
  }

  /// Shutdown the Haveno daemon and stop the process if applicable.
  Future<void> shutdownServer() async {
    try {
      await disconnect();
      await _shutdownServerClient.stop(StopRequest());
      await _terminate(_process);
    } catch (e) {
      stderr.writeln('Error gracefully shutting down havenod: $e');
      final process = _process;
      if (process != null) {
        try {
          process.kill();
          await process.exitCode.timeout(const Duration(seconds: 10));
        } on TimeoutException {
          process.kill(ProcessSignal.sigkill);
        }
      }
    }
  }

  // ------------------------------ VERSION ----------------------------------

  /// Get the Haveno version.
  Future<String> getVersion() => _guard(
        () async =>
            (await _getVersionClient.getVersion(GetVersionRequest())).version,
      );

  /// Check whether the application is fully initialized with an account and a
  /// connection to the Haveno network.
  Future<bool> isAppInitialized() => _guard(
        () async => (await _accountClient.isAppInitialized(
          IsAppInitializedRequest(),
        ))
            .isAppInitialized,
      );

  /// Wait for the application to be fully initialized.
  Future<void> awaitAppInitialized() async {
    final completer = Completer<void>();
    var listenerAdded = false;
    var listenerRemoved = false;
    late final void Function(NotificationMessage) listener;

    Future<void> resolveOnce() async {
      if (completer.isCompleted) return;
      listenerRemoved = true;
      await removeNotificationListener(listener);
      if (!completer.isCompleted) completer.complete();
    }

    listener = (notification) {
      if (notification.type ==
          NotificationMessage_NotificationType.APP_INITIALIZED) {
        unawaited(resolveOnce());
      }
    };

    try {
      await addNotificationListener(listener);
      listenerAdded = true;
      if (await isAppInitialized()) {
        await resolveOnce();
      }
      await completer.future;
    } on HavenoError {
      rethrow;
    } catch (e) {
      throw HavenoError(e.toString());
    } finally {
      if (listenerAdded && !listenerRemoved) {
        try {
          await removeNotificationListener(listener);
        } on HavenoError {
          // The stream may already be gone; nothing left to clean up.
        }
      }
    }
  }

  /// Whether the client is connected and authenticated with the daemon.
  Future<bool> isConnectedToDaemon() async {
    try {
      await getVersion();
      return true;
    } catch (_) {
      return false;
    }
  }

  // ------------------------------ ACCOUNT ----------------------------------

  /// Whether the Haveno account exists.
  Future<bool> accountExists() => _guard(
        () async => (await _accountClient.accountExists(AccountExistsRequest()))
            .accountExists,
      );

  /// Whether the Haveno account is open and authenticated.
  Future<bool> isAccountOpen() => _guard(
        () async => (await _accountClient.isAccountOpen(IsAccountOpenRequest()))
            .isAccountOpen,
      );

  /// Create and open a new Haveno account.
  ///
  /// Optionally restores the main wallet from [seed]. [restoreHeight] and
  /// [restoreDate] select the scan start; omit both to scan from genesis.
  /// Restoring from a seed requires a daemon started with
  /// `--passwordRequired=true`.
  Future<void> createAccount(
    String password, {
    String? seed,
    int? restoreHeight,
    String? restoreDate,
  }) async {
    try {
      if (seed != null || restoreHeight != null || restoreDate != null) {
        if (seed == null || seed.trim().isEmpty) {
          throw HavenoError('Wallet seed is required');
        }
        final date = _validateRestorePoint(restoreHeight, restoreDate);
        final request = CreateAccountFromSeedRequest(
          password: password,
          seed: seed,
        );
        if (restoreHeight != null) {
          request.restoreHeight = Int64(restoreHeight);
        }
        if (date != null) request.restoreDate = date;
        await _accountClient.createAccountFromSeed(request);
      } else {
        await _accountClient.createAccount(
          CreateAccountRequest(password: password),
        );
      }
      await awaitAppInitialized();
    } on HavenoError {
      rethrow;
    } on GrpcError catch (e) {
      throw HavenoError(e.message ?? 'gRPC error ${e.code}', e.code);
    } catch (e) {
      throw HavenoError(e.toString());
    }
  }

  /// Open an existing Haveno account.
  Future<void> openAccount(String password) async {
    await _guard(
      () => _accountClient.openAccount(OpenAccountRequest(password: password)),
    );
    await awaitAppInitialized();
  }

  /// Change the Haveno account password.
  Future<void> changePassword(String oldPassword, String newPassword) => _guard(
        () => _accountClient.changePassword(
          ChangePasswordRequest(
            oldPassword: oldPassword,
            newPassword: newPassword,
          ),
        ),
      );

  /// Close the currently open account.
  Future<void> closeAccount() =>
      _guard(() => _accountClient.closeAccount(CloseAccountRequest()));

  /// Permanently delete the Haveno account.
  Future<void> deleteAccount() =>
      _guard(() => _accountClient.deleteAccount(DeleteAccountRequest()));

  /// Backup the account, writing zip chunks to [sink].
  ///
  /// Returns the total number of bytes written.
  Future<int> backupAccount(StreamSink<List<int>> sink) async {
    try {
      var total = 0;
      final stream = _accountClient.backupAccount(BackupAccountRequest());
      await for (final reply in stream) {
        total += reply.zipBytes.length;
        sink.add(reply.zipBytes);
      }
      return total;
    } on GrpcError catch (e) {
      throw HavenoError(e.message ?? 'gRPC error ${e.code}', e.code);
    } catch (e) {
      throw HavenoError(e.toString());
    }
  }

  /// Restore the account from zipped bytes.
  ///
  /// Requests are chunked below the maximum gRPC envelope size.
  Future<void> restoreAccount(Uint8List zipBytes) async {
    if (zipBytes.isEmpty) throw HavenoError('Zip bytes must not be empty');
    const chunkSize = 4000000;
    final totalLength = zipBytes.length;
    for (var offset = 0; offset < totalLength; offset += chunkSize) {
      final end =
          (offset + chunkSize < totalLength) ? offset + chunkSize : totalLength;
      await _restoreAccountChunk(
        Uint8List.sublistView(zipBytes, offset, end),
        offset,
        totalLength,
        end < totalLength,
      );
    }
  }

  Future<void> _restoreAccountChunk(
    List<int> zipBytes,
    int offset,
    int totalLength,
    bool hasMore,
  ) =>
      _guard(
        () => _accountClient.restoreAccount(
          RestoreAccountRequest(
            zipBytes: zipBytes,
            offset: Int64(offset),
            totalLength: Int64(totalLength),
            hasMore: hasMore,
          ),
        ),
      );

  /// Restore the main wallet from a seed, removing open offers and restarting
  /// the daemon. Reopen the account after reconnecting.
  Future<void> restoreXmrWalletFromSeed(
    String seed, {
    int? restoreHeight,
    String? restoreDate,
  }) async {
    if (seed.trim().isEmpty) throw HavenoError('Wallet seed is required');
    final date = _validateRestorePoint(restoreHeight, restoreDate);
    await _guard(() async {
      final request = RestoreXmrWalletFromSeedRequest(seed: seed);
      if (restoreHeight != null) {
        request.restoreHeight = Int64(restoreHeight);
      }
      if (date != null) request.restoreDate = date;
      await _accountClient.restoreXmrWalletFromSeed(request);
    });
  }

  // --------------------------- NOTIFICATIONS -------------------------------

  /// Add a listener to receive notifications from the daemon.
  Future<void> addNotificationListener(
    void Function(NotificationMessage) listener,
  ) async {
    _notificationListeners.add(listener);
    await _updateNotificationListenerRegistration();
  }

  /// Remove a notification listener.
  Future<void> removeNotificationListener(
    void Function(NotificationMessage) listener,
  ) async {
    final index = _notificationListeners.indexOf(listener);
    if (index < 0) {
      throw HavenoError('Notification listener is not registered');
    }
    _notificationListeners.removeAt(index);
    await _updateNotificationListenerRegistration();
  }

  void _onNotification(NotificationMessage notification) {
    for (final listener in List<void Function(NotificationMessage)>.of(
        _notificationListeners)) {
      listener(notification);
    }
  }

  Future<void> _updateNotificationListenerRegistration() async {
    try {
      final listening = _notificationListeners.isNotEmpty;
      if ((listening && _notificationStream != null) ||
          (!listening && _notificationStream == null)) {
        return;
      }
      if (listening) {
        _notificationReconnectTimer?.cancel();
        late final StreamSubscription<NotificationMessage> subscription;
        subscription = _notificationsClient
            .registerNotificationListener(RegisterNotificationListenerRequest())
            .listen(
          _onNotification,
          onError: (Object error) {
            if (!identical(_notificationStream, subscription)) return;
            _notificationStream = null;
            _scheduleNotificationReconnect();
            unawaited(subscription.cancel());
          },
          onDone: () {
            if (!identical(_notificationStream, subscription)) return;
            _notificationStream = null;
            _scheduleNotificationReconnect();
          },
          cancelOnError: false,
        );
        _notificationStream = subscription;

        _stopKeepAlive();
        var firstRequest = true;
        _keepAliveLooper = TaskLooper(() async {
          if (firstRequest) {
            firstRequest = false;
            return;
          }
          try {
            await _sendNotification(
              NotificationMessage(
                type: NotificationMessage_NotificationType.KEEP_ALIVE,
                timestamp: Int64(DateTime.now().millisecondsSinceEpoch),
              ),
            );
          } catch (e) {
            HavenoUtils.log(
              0,
              'Error sending keep alive request to Haveno daemon $_url: $e',
            );
          }
        });
        _keepAliveLooper!.start(_notificationKeepAlivePeriod.inMilliseconds);
        if (_notificationRegistrationDelay > Duration.zero) {
          await Future<void>.delayed(_notificationRegistrationDelay);
        }
      } else {
        await _notificationStream?.cancel();
        _notificationStream = null;
        _stopKeepAlive();
      }
    } on HavenoError {
      rethrow;
    } on GrpcError catch (e) {
      throw HavenoError(e.message ?? 'gRPC error ${e.code}', e.code);
    } catch (e) {
      throw HavenoError(e.toString());
    }
  }

  void _stopKeepAlive() {
    if (_keepAliveLooper?.isStarted ?? false) {
      _keepAliveLooper!.stop();
    }
    _keepAliveLooper = null;
  }

  void _scheduleNotificationReconnect() {
    if (_disposed || _notificationListeners.isEmpty) return;
    _notificationReconnectTimer?.cancel();
    _notificationReconnectTimer = Timer(_notificationReconnectDelay, () {
      if (_disposed || _notificationListeners.isEmpty) return;
      unawaited(_updateNotificationListenerRegistration());
    });
  }

  Future<void> _sendNotification(NotificationMessage notification) => _guard(
        () => _notificationsClient.sendNotification(
          SendNotificationRequest(notification: notification),
        ),
      );

  // -------------------------- MONERO CONNECTIONS ---------------------------

  /// Whether the client is connected to the Monero network.
  Future<bool> isConnectedToMonero() async {
    final connection = await getMoneroConnection();
    return connection != null &&
        connection.onlineStatus == UrlConnection_OnlineStatus.ONLINE &&
        connection.authenticationStatus !=
            UrlConnection_AuthenticationStatus.NOT_AUTHENTICATED;
  }

  /// Add a Monero daemon connection, either a URL string or a [UrlConnection].
  Future<void> addMoneroConnection(Object connection) => _guard(() async {
        final request = AddConnectionRequest(
          connection: connection is String
              ? UrlConnection(url: connection)
              : connection as UrlConnection,
        );
        await _xmrConnectionsClient.addConnection(request);
      });

  /// Remove a Monero daemon connection by URL.
  Future<void> removeMoneroConnection(String url) => _guard(
        () => _xmrConnectionsClient.removeConnection(
          RemoveConnectionRequest(url: url),
        ),
      );

  /// Get the current Monero daemon connection.
  Future<UrlConnection?> getMoneroConnection() => _guard(() async {
        final reply = await _xmrConnectionsClient.getConnection(
          GetConnectionRequest(),
        );
        return reply.hasConnection() ? reply.connection : null;
      });

  /// Get all Monero daemon connections.
  Future<List<UrlConnection>> getMoneroConnections() => _guard(() async {
        final reply = await _xmrConnectionsClient.getConnections(
          GetConnectionsRequest(),
        );
        return reply.connections;
      });

  /// Set the current Monero daemon connection.
  ///
  /// Accepts a URL [String] or a [UrlConnection]. Passing null disconnects.
  Future<void> setMoneroConnection([Object? connection]) => _guard(() async {
        final request = SetConnectionRequest();
        if (connection is String) {
          request.url = connection;
        } else if (connection is UrlConnection) {
          request.connection = connection;
        } else if (connection != null) {
          throw HavenoError('Connection must be a String or UrlConnection');
        }
        await _xmrConnectionsClient.setConnection(request);
      });

  /// Check the current Monero daemon connection.
  Future<UrlConnection?> checkMoneroConnection() => _guard(() async {
        final reply = await _xmrConnectionsClient.checkConnection(
          CheckConnectionRequest(),
        );
        return reply.hasConnection() ? reply.connection : null;
      });

  /// Get the best connection ordered by priority then response time.
  Future<UrlConnection?> getBestConnection() => _guard(() async {
        final reply = await _xmrConnectionsClient.getBestConnection(
          GetBestConnectionRequest(),
        );
        return reply.hasConnection() ? reply.connection : null;
      });

  /// Enable or disable automatic connection switching.
  Future<void> setAutoSwitch(bool autoSwitch) => _guard(
        () => _xmrConnectionsClient.setAutoSwitch(
          SetAutoSwitchRequest(autoSwitch: autoSwitch),
        ),
      );

  /// Get the current auto switch setting.
  Future<bool> getAutoSwitch() => _guard(
        () async => (await _xmrConnectionsClient.getAutoSwitch(
          GetAutoSwitchRequest(),
        ))
            .autoSwitch,
      );

  // ----------------------------- XMR NODE ----------------------------------

  /// Whether the daemon is running a local Monero node.
  Future<bool> isMoneroNodeOnline() => _guard(
        () async => (await _xmrNodeClient.isXmrNodeOnline(
          IsXmrNodeOnlineRequest(),
        ))
            .isRunning,
      );

  /// Get the current local Monero node settings.
  Future<pb.XmrNodeSettings?> getMoneroNodeSettings() => _guard(() async {
        final reply = await _xmrNodeClient.getXmrNodeSettings(
          GetXmrNodeSettingsRequest(),
        );
        return reply.hasSettings() ? reply.settings : null;
      });

  /// Start the local Monero node.
  Future<void> startMoneroNode(pb.XmrNodeSettings settings) => _guard(
        () => _xmrNodeClient.startXmrNode(
          StartXmrNodeRequest(settings: settings),
        ),
      );

  /// Stop the local Monero node.
  Future<void> stopMoneroNode() =>
      _guard(() => _xmrNodeClient.stopXmrNode(StopXmrNodeRequest()));

  // --------------------------- DISPUTE AGENTS ------------------------------

  /// Register as a dispute agent.
  Future<void> registerDisputeAgent(
    String disputeAgentType,
    String registrationKey,
  ) =>
      _guard(
        () => _disputeAgentsClient.registerDisputeAgent(
          RegisterDisputeAgentRequest(
            disputeAgentType: disputeAgentType,
            registrationKey: registrationKey,
          ),
        ),
      );

  /// Unregister as a dispute agent.
  Future<void> unregisterDisputeAgent(String disputeAgentType) => _guard(
        () => _disputeAgentsClient.unregisterDisputeAgent(
          UnregisterDisputeAgentRequest(disputeAgentType: disputeAgentType),
        ),
      );

  // ------------------------------ WALLET -----------------------------------

  /// Get heights of the Monero wallet.
  Future<GetWalletHeightReply> getWalletHeights() => _guard(
        () => _walletsClient.getHeight(GetWalletHeightRequest()),
      );

  /// Get the user's XMR balances.
  Future<XmrBalanceInfo> getBalances() => _guard(() async {
        final reply = await _walletsClient.getBalances(
          GetBalancesRequest(currencyCode: 'XMR'),
        );
        final balances = reply.balances;
        if (!balances.hasXmr()) {
          throw HavenoError('Daemon did not return XMR balances');
        }
        return balances.xmr;
      });

  /// Get the mnemonic seed phrase of the Monero wallet.
  Future<String> getXmrSeed() => _guard(
        () async => (await _walletsClient.getXmrSeed(GetXmrSeedRequest())).seed,
      );

  /// Get the primary address of the Monero wallet.
  Future<String> getXmrPrimaryAddress() => _guard(
        () async => (await _walletsClient.getXmrPrimaryAddress(
          GetXmrPrimaryAddressRequest(),
        ))
            .primaryAddress,
      );

  /// Get a new subaddress to receive deposits.
  Future<String> getXmrNewSubaddress() => _guard(
        () async => (await _walletsClient.getXmrNewSubaddress(
          GetXmrNewSubaddressRequest(),
        ))
            .subaddress,
      );

  /// Get all transactions in the Monero wallet.
  Future<List<XmrTx>> getXmrTxs() => _guard(() async {
        return (await _walletsClient.getXmrTxs(GetXmrTxsRequest())).txs;
      });

  /// Get a transaction by hash.
  Future<XmrTx?> getXmrTx(String txHash) async {
    for (final tx in await getXmrTxs()) {
      if (tx.hash == txHash) return tx;
    }
    return null;
  }

  /// Create but do not relay a transaction.
  Future<XmrTx> createXmrTx(List<XmrDestination> destinations) =>
      _guard(() async {
        final reply = await _walletsClient.createXmrTx(
          CreateXmrTxRequest(destinations: destinations),
        );
        if (!reply.hasTx()) {
          throw HavenoError('Daemon did not return a transaction');
        }
        return reply.tx;
      });

  /// Create but do not relay transactions sweeping all wallet funds.
  Future<List<XmrTx>> createXmrSweepTxs(String address) => _guard(() async {
        return (await _walletsClient.createXmrSweepTxs(
          CreateXmrSweepTxsRequest(address: address),
        ))
            .txs;
      });

  /// Relay previously created transactions, returning their hashes.
  Future<List<String>> relayXmrTxs(List<String> metadatas) => _guard(() async {
        return (await _walletsClient.relayXmrTxs(
          RelayXmrTxsRequest(metadatas: metadatas),
        ))
            .hashes;
      });

  // ------------------------------- PRICES ----------------------------------

  /// Get all asset codes with price information.
  Future<List<String>> getPricedAssetCodes() async {
    final assetCodes = <String>[];
    for (final price in await getPrices()) {
      assetCodes.add(price.currencyCode);
    }
    return assetCodes;
  }

  /// Get the current market price per 1 XMR in [assetCode].
  ///
  /// Returns null when the daemon reports the price is not found or not
  /// available.
  Future<double?> getPrice(String assetCode) async {
    try {
      final reply = await _priceClient.getMarketPrice(
        MarketPriceRequest(currencyCode: assetCode),
      );
      return reply.price;
    } on GrpcError catch (e) {
      final message = e.message ?? '';
      if (message.contains('not found') || message.contains('not available')) {
        return null;
      }
      throw HavenoError(e.message ?? 'gRPC error ${e.code}', e.code);
    } catch (e) {
      final message = e.toString();
      if (message.contains('not found') || message.contains('not available')) {
        return null;
      }
      if (e is HavenoError) rethrow;
      throw HavenoError(message);
    }
  }

  /// Get the current market prices of all assets.
  Future<List<MarketPriceInfo>> getPrices() => _guard(() async {
        return (await _priceClient.getMarketPrices(MarketPricesRequest()))
            .marketPrice;
      });

  /// Get the market depth of [assetCode].
  Future<MarketDepthInfo> getMarketDepth(String assetCode) => _guard(() async {
        final reply = await _priceClient.getMarketDepth(
          MarketDepthRequest(currencyCode: assetCode),
        );
        if (!reply.hasMarketDepth()) {
          throw HavenoError('Daemon did not return market depth');
        }
        return reply.marketDepth;
      });

  // ------------------------------- PAYMENTS --------------------------------

  /// Get payment methods, optionally filtered by [assetCode].
  Future<List<pb.PaymentMethod>> getPaymentMethods([String? assetCode]) =>
      _guard(() async {
        _paymentMethods ??= (await _paymentAccountsClient.getPaymentMethods(
          GetPaymentMethodsRequest(),
        ))
            .paymentMethods;
        if (assetCode == null) return _paymentMethods!;
        return _paymentMethods!
            .where((method) => method.supportedAssetCodes.contains(assetCode))
            .toList();
      });

  /// Get payment accounts.
  Future<List<pb.PaymentAccount>> getPaymentAccounts() => _guard(() async {
        return (await _paymentAccountsClient.getPaymentAccounts(
          GetPaymentAccountsRequest(),
        ))
            .paymentAccounts;
      });

  /// Get a payment account by id.
  Future<pb.PaymentAccount> getPaymentAccount(String paymentAccountId) async {
    for (final account in await getPaymentAccounts()) {
      if (account.id == paymentAccountId) return account;
    }
    throw HavenoError('No payment account with id $paymentAccountId');
  }

  /// Get a form for the given payment method.
  Future<pb.PaymentAccountForm> getPaymentAccountForm(Object paymentMethodId) =>
      _guard(() async {
        final id = HavenoUtils.getPaymentMethodId(paymentMethodId);
        final reply = await _paymentAccountsClient.getPaymentAccountForm(
          GetPaymentAccountFormRequest(paymentMethodId: id),
        );
        if (!reply.hasPaymentAccountForm()) {
          throw HavenoError('Daemon did not return a payment account form');
        }
        return reply.paymentAccountForm;
      });

  /// Get a form from a payment account payload.
  Future<pb.PaymentAccountForm> getPaymentAccountPayloadForm(
    pb.PaymentAccountPayload payload,
  ) =>
      _guard(() async {
        final reply = await _paymentAccountsClient.getPaymentAccountForm(
          GetPaymentAccountFormRequest(paymentAccountPayload: payload),
        );
        if (!reply.hasPaymentAccountForm()) {
          throw HavenoError('Daemon did not return a payment account form');
        }
        return reply.paymentAccountForm;
      });

  /// Validate a form field value.
  Future<void> validateFormField(
    pb.PaymentAccountForm form,
    pb.PaymentAccountFormField_FieldId fieldId,
    String value,
  ) =>
      _guard(
        () => _paymentAccountsClient.validateFormField(
          ValidateFormFieldRequest(form: form, fieldId: fieldId, value: value),
        ),
      );

  /// Create a payment account from a completed form.
  Future<pb.PaymentAccount> createPaymentAccount(
    pb.PaymentAccountForm form,
  ) =>
      _guard(() async {
        final reply = await _paymentAccountsClient.createPaymentAccount(
          CreatePaymentAccountRequest(paymentAccountForm: form),
        );
        if (!reply.hasPaymentAccount()) {
          throw HavenoError('Daemon did not return a payment account');
        }
        return reply.paymentAccount;
      });

  /// Create a crypto payment account.
  Future<pb.PaymentAccount> createCryptoPaymentAccount(
    String accountName,
    String assetCode,
    String address, {
    bool? instant,
  }) =>
      _guard(() async {
        final request = CreateCryptoCurrencyPaymentAccountRequest(
          accountName: accountName,
          currencyCode: assetCode,
          address: address,
        );
        if (instant != null) request.tradeInstant = instant;
        final reply = await _paymentAccountsClient
            .createCryptoCurrencyPaymentAccount(request);
        if (!reply.hasPaymentAccount()) {
          throw HavenoError('Daemon did not return a payment account');
        }
        return reply.paymentAccount;
      });

  /// Delete a payment account.
  Future<void> deletePaymentAccount(String paymentAccountId) => _guard(
        () => _paymentAccountsClient.deletePaymentAccount(
          DeletePaymentAccountRequest(paymentAccountId: paymentAccountId),
        ),
      );

  // ------------------------------- OFFERS ----------------------------------

  /// Get available offers to buy or sell XMR.
  ///
  /// When [direction] is omitted, offers in both directions are returned.
  Future<List<OfferInfo>> getOffers(
    String assetCode, [
    pb.OfferDirection? direction,
  ]) async {
    if (direction == null) {
      return <OfferInfo>[
        ...await getOffers(assetCode, pb.OfferDirection.BUY),
        ...await getOffers(assetCode, pb.OfferDirection.SELL),
      ];
    }
    return _guard(() async {
      final reply = await _offersClient.getOffers(
        GetOffersRequest(
          direction: direction == pb.OfferDirection.BUY ? 'buy' : 'sell',
          currencyCode: assetCode,
        ),
      );
      return reply.offers;
    });
  }

  /// Get the user's posted offers.
  Future<List<OfferInfo>> getMyOffers({
    String? assetCode,
    pb.OfferDirection? direction,
  }) =>
      _guard(() async {
        final request = GetMyOffersRequest();
        if (assetCode != null) request.currencyCode = assetCode;
        if (direction != null) {
          request.direction =
              direction == pb.OfferDirection.BUY ? 'buy' : 'sell';
        }
        final reply = await _offersClient.getMyOffers(request);
        return reply.offers;
      });

  /// Get one of the user's offers by id.
  Future<OfferInfo> getMyOffer(String offerId) => _guard(() async {
        final reply = await _offersClient.getMyOffer(
          GetMyOfferRequest(id: offerId),
        );
        if (!reply.hasOffer()) {
          throw HavenoError('Daemon did not return an offer');
        }
        return reply.offer;
      });

  /// Post or clone an offer.
  Future<OfferInfo> postOffer(PostOfferConfig config) => _guard(() async {
        final request = PostOfferRequest();
        if (config.direction != null) {
          request.direction =
              config.direction == pb.OfferDirection.BUY ? 'buy' : 'sell';
        }
        if (config.amount != null) {
          request.amount = Int64.parseInt(config.amount.toString());
        }
        if (config.minAmount != null) {
          request.minAmount = Int64.parseInt(config.minAmount.toString());
        } else if (config.amount != null) {
          request.minAmount = Int64.parseInt(config.amount.toString());
        }
        if (config.assetCode != null) request.currencyCode = config.assetCode!;
        if (config.paymentAccountId != null) {
          request.paymentAccountId = config.paymentAccountId!;
        }
        if (config.securityDepositPct != null) {
          request.securityDepositPct = config.securityDepositPct!;
        }
        request.useMarketBasedPrice = config.price == null;
        if (config.price != null) {
          request.price = _formatNumber(config.price!);
        }
        if (config.marketPriceMarginPct != null) {
          request.marketPriceMarginPct = config.marketPriceMarginPct!;
        }
        if (config.triggerPrice != null) {
          request.triggerPrice = _formatNumber(config.triggerPrice!);
        }
        if (config.reserveExactAmount ?? false) {
          request.reserveExactAmount = true;
        }
        if (config.isPrivateOffer ?? false) request.isPrivateOffer = true;
        if (config.buyerAsTakerWithoutDeposit ?? false) {
          request.buyerAsTakerWithoutDeposit = true;
        }
        if (config.requireSignedTaker ?? false) {
          request.requireSignedTaker = true;
        }
        if (config.extraInfo != null) request.extraInfo = config.extraInfo!;
        if (config.sourceOfferId != null) {
          request.sourceOfferId = config.sourceOfferId!;
        }
        final reply = await _offersClient.postOffer(request);
        if (!reply.hasOffer()) {
          throw HavenoError('Daemon did not return an offer');
        }
        return reply.offer;
      });

  /// Edit an existing offer.
  Future<OfferInfo> editOffer(EditOfferConfig config) => _guard(() async {
        final request = EditOfferRequest(offerId: config.offerId);
        if (config.assetCode != null) {
          request.currencyCode = config.assetCode!;
        }
        if (config.price != null) {
          request.price = _formatNumber(config.price!);
        }
        request.useMarketBasedPrice = config.price == null;
        request.marketPriceMarginPct = config.marketPriceMarginPct ?? 0;
        if (config.triggerPrice != null) {
          request.triggerPrice = _formatNumber(config.triggerPrice!);
        }
        if (config.paymentAccountId != null) {
          request.paymentAccountId = config.paymentAccountId!;
        }
        request.extraInfo = config.extraInfo ?? '';
        final reply = await _offersClient.editOffer(request);
        if (!reply.hasOffer()) {
          throw HavenoError('Daemon did not return an offer');
        }
        return reply.offer;
      });

  /// Deactivate an offer.
  Future<void> deactivateOffer(String offerId) => _guard(
        () => _offersClient.deactivateOffer(
          DeactivateOfferRequest(offerId: offerId),
        ),
      );

  /// Activate an offer.
  Future<void> activateOffer(String offerId) => _guard(
        () => _offersClient.activateOffer(
          ActivateOfferRequest(offerId: offerId),
        ),
      );

  /// Remove a posted offer, releasing its reserved funds.
  Future<void> removeOffer(String offerId) => _guard(
        () => _offersClient.cancelOffer(CancelOfferRequest(id: offerId)),
      );

  // ------------------------------- TRADES ----------------------------------

  /// Take an offer.
  ///
  /// [amount] defaults to the maximum offer amount. [challenge] is required for
  /// private offers.
  Future<TradeInfo> takeOffer(
    String offerId,
    String paymentAccountId, {
    BigInt? amount,
    String? challenge,
  }) async {
    try {
      final request = TakeOfferRequest(
        offerId: offerId,
        paymentAccountId: paymentAccountId,
      );
      if (amount != null) request.amount = Int64.parseInt(amount.toString());
      if (challenge != null) request.challenge = challenge;
      final reply = await _tradesClient.takeOffer(request);
      if (reply.hasTrade()) return reply.trade;
      final reason = reply.failureReason;
      throw HavenoError(
        reason.description,
        reason.availabilityResult.value,
      );
    } on HavenoError {
      rethrow;
    } on GrpcError catch (e) {
      throw HavenoError(e.message ?? 'gRPC error ${e.code}', e.code);
    } catch (e) {
      throw HavenoError(e.toString());
    }
  }

  /// Get a trade by id.
  Future<TradeInfo> getTrade(String tradeId) => _guard(() async {
        final reply = await _tradesClient.getTrade(
          GetTradeRequest(tradeId: tradeId),
        );
        if (!reply.hasTrade()) {
          throw HavenoError('Daemon did not return a trade');
        }
        return reply.trade;
      });

  /// Get all trade statistics.
  Future<List<pb.TradeStatistics3>> getTradeStatistics() => _guard(() async {
        return (await _getTradeStatisticsClient.getTradeStatistics(
          GetTradeStatisticsRequest(),
        ))
            .tradeStatistics;
      });

  /// Get trades, optionally filtered by [category].
  Future<List<TradeInfo>> getTrades([GetTradesRequest_Category? category]) =>
      _guard(() async {
        final request = GetTradesRequest();
        if (category != null) request.category = category;
        return (await _tradesClient.getTrades(request)).trades;
      });

  /// Confirm a payment is sent.
  Future<void> confirmPaymentSent(String tradeId) => _guard(
        () => _tradesClient.confirmPaymentSent(
          ConfirmPaymentSentRequest(tradeId: tradeId),
        ),
      );

  /// Confirm a payment is received.
  Future<void> confirmPaymentReceived(String tradeId) => _guard(
        () => _tradesClient.confirmPaymentReceived(
          ConfirmPaymentReceivedRequest(tradeId: tradeId),
        ),
      );

  /// Ask the trade peer to cancel a trade, or agree to their request.
  Future<void> requestCancelTrade(String tradeId) => _guard(
        () => _tradesClient.requestCancelTrade(
          RequestCancelTradeRequest(tradeId: tradeId),
        ),
      );

  /// Cancel a trade as the buyer after the seller asked or agreed to cancel.
  Future<void> confirmCancelTrade(String tradeId) => _guard(
        () => _tradesClient.confirmCancelTrade(
          ConfirmCancelTradeRequest(tradeId: tradeId),
        ),
      );

  /// Decline the trade peer's request to cancel a trade.
  Future<void> declineCancelTrade(String tradeId) => _guard(
        () => _tradesClient.declineCancelTrade(
          DeclineCancelTradeRequest(tradeId: tradeId),
        ),
      );

  /// Acknowledge that a trade has completed.
  Future<void> completeTrade(String tradeId) => _guard(
        () => _tradesClient.completeTrade(
          CompleteTradeRequest(tradeId: tradeId),
        ),
      );

  /// Get all chat messages for a trade.
  Future<List<pb.ChatMessage>> getChatMessages(String tradeId) =>
      _guard(() async {
        return (await _tradesClient.getChatMessages(
          GetChatMessagesRequest(tradeId: tradeId),
        ))
            .message;
      });

  /// Send a trade chat message.
  Future<void> sendChatMessage(String tradeId, String message) => _guard(
        () => _tradesClient.sendChatMessage(
          SendChatMessageRequest(tradeId: tradeId, message: message),
        ),
      );

  // ------------------------------ DISPUTES ---------------------------------

  /// Get a dispute by trade id.
  Future<pb.Dispute> getDispute(String tradeId) => _guard(() async {
        final reply = await _disputesClient.getDispute(
          GetDisputeRequest(tradeId: tradeId),
        );
        if (!reply.hasDispute()) {
          throw HavenoError('Daemon did not return a dispute');
        }
        return reply.dispute;
      });

  /// Get all disputes.
  Future<List<pb.Dispute>> getDisputes() => _guard(() async {
        return (await _disputesClient.getDisputes(GetDisputesRequest()))
            .disputes;
      });

  /// Open a dispute for a trade.
  Future<void> openDispute(String tradeId) => _guard(
        () => _disputesClient.openDispute(
          OpenDisputeRequest(tradeId: tradeId),
        ),
      );

  /// Resolve a dispute.
  Future<void> resolveDispute(
    String tradeId,
    pb.DisputeResult_Winner winner,
    pb.DisputeResult_Reason reason,
    String summaryNotes, {
    BigInt? customWinnerAmount,
  }) =>
      _guard(
        () => _disputesClient.resolveDispute(
          ResolveDisputeRequest(
            tradeId: tradeId,
            winner: winner,
            reason: reason,
            summaryNotes: summaryNotes,
            customPayoutAmount: customWinnerAmount == null
                ? Int64.ZERO
                : Int64.parseInt(customWinnerAmount.toString()),
          ),
        ),
      );

  /// Send a dispute chat message.
  Future<void> sendDisputeChatMessage(
    String disputeId,
    String message,
    List<pb.Attachment> attachments,
  ) =>
      _guard(
        () => _disputesClient.sendDisputeChatMessage(
          SendDisputeChatMessageRequest(
            disputeId: disputeId,
            message: message,
            attachments: attachments,
          ),
        ),
      );

  // ------------------------------- HELPERS ---------------------------------

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on HavenoError {
      rethrow;
    } on GrpcError catch (e) {
      throw HavenoError(e.message ?? 'gRPC error ${e.code}', e.code);
    } catch (e) {
      throw HavenoError(e.toString());
    }
  }

  static String _formatNumber(double value) => value == value.truncateToDouble()
      ? value.toInt().toString()
      : value.toString();

  static Uri _parseUrl(String url) {
    Uri uri;
    try {
      uri = Uri.parse(url.contains('://') ? url : 'http://$url');
    } on FormatException catch (e) {
      throw HavenoError('Invalid Haveno daemon URL: $url (${e.message})');
    }
    if (!uri.hasScheme || uri.host.isEmpty) {
      throw HavenoError('Invalid Haveno daemon URL: $url');
    }
    return uri;
  }

  /// Validate a restore height or date, returning the trimmed date.
  static String? _validateRestorePoint(
      int? restoreHeight, String? restoreDate) {
    if (restoreHeight != null &&
        (restoreHeight < 0 || restoreHeight > 9007199254740991)) {
      throw HavenoError('Restore height must be a nonnegative safe integer');
    }
    final date = restoreDate?.trim();
    if (date == null || date.isEmpty) return null;
    if (restoreHeight != null) {
      throw HavenoError('Specify either a restore height or a restore date');
    }
    final parsed = DateTime.tryParse(date);
    final validFormat = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date);
    if (!validFormat ||
        parsed == null ||
        parsed.toIso8601String().substring(0, 10) != date) {
      throw HavenoError('Restore date must be a valid YYYY-MM-DD date');
    }
    final todayUtc = DateTime.now().toUtc().toIso8601String().substring(0, 10);
    if (date.compareTo(todayUtc) > 0) {
      throw HavenoError('Restore date cannot be in the future (UTC)');
    }
    return date;
  }
}
