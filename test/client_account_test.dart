import 'dart:async';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:haveno_dart_client/haveno_dart_client.dart';
import 'package:test/test.dart';

import 'support/fake_daemon.dart';

void main() {
  late FakeDaemon server;
  late HavenoClient client;

  setUp(() async {
    server = await FakeDaemon.start();
    client = clientFor(server);
  });

  tearDown(() async {
    await client.close();
    await server.stop();
  });

  /// Sets up the calls `awaitAppInitialized` needs and returns a broadcast
  /// notification stream.
  StreamController<NotificationMessage> setUpAppInitialized() {
    final notifications = StreamController<NotificationMessage>.broadcast();
    addTearDown(notifications.close);
    server.streaming<RegisterNotificationListenerRequest, NotificationMessage>(
      service: 'Notifications',
      method: 'RegisterNotificationListener',
      request: RegisterNotificationListenerRequest.fromBuffer,
      response: NotificationMessage.new,
      handler: (call, request) => notifications.stream,
    );
    server.unary<SendNotificationRequest, SendNotificationReply>(
      service: 'Notifications',
      method: 'SendNotification',
      request: SendNotificationRequest.fromBuffer,
      response: SendNotificationReply.new,
      handler: (call, request) => SendNotificationReply(),
    );
    server.unary<IsAppInitializedRequest, IsAppInitializedReply>(
      service: 'Account',
      method: 'IsAppInitialized',
      request: IsAppInitializedRequest.fromBuffer,
      response: IsAppInitializedReply.new,
      handler: (call, request) => IsAppInitializedReply(isAppInitialized: true),
    );
    return notifications;
  }

  void setUpCreateAccount() {
    server.unary<CreateAccountRequest, CreateAccountReply>(
      service: 'Account',
      method: 'CreateAccount',
      request: CreateAccountRequest.fromBuffer,
      response: CreateAccountReply.new,
      handler: (call, request) => CreateAccountReply(),
    );
    server.unary<CreateAccountFromSeedRequest, CreateAccountFromSeedReply>(
      service: 'Account',
      method: 'CreateAccountFromSeed',
      request: CreateAccountFromSeedRequest.fromBuffer,
      response: CreateAccountFromSeedReply.new,
      handler: (call, request) => CreateAccountFromSeedReply(),
    );
  }

  group('construction', () {
    test('requires url and password', () {
      expect(() => HavenoClient('', 'x'), throwsA(isA<HavenoError>()));
      expect(() => HavenoClient(server.url, ''), throwsA(isA<HavenoError>()));
      expect(() => HavenoClient(':://bad', 'x'), throwsA(isA<HavenoError>()));
    });

    test('accepts a URL without a scheme', () async {
      final bare = HavenoClient('127.0.0.1:${server.port}', 'secret');
      addTearDown(bare.close);
      server.unary<GetVersionRequest, GetVersionReply>(
        service: 'GetVersion',
        method: 'GetVersion',
        request: GetVersionRequest.fromBuffer,
        response: GetVersionReply.new,
        handler: (call, request) => GetVersionReply(version: '9.9.9'),
      );
      expect(await bare.getVersion(), '9.9.9');
    });

    test('exposes url and lifecycle metadata', () {
      expect(client.getUrl(), server.url);
      expect(client.getProcess(), isNull);
      expect(client.getAppName(), isNull);
      expect(client.getWalletRpcPort(), isNull);
      expect(() => client.setProcessLogging(true), throwsA(isA<HavenoError>()));
    });
  });

  group('version and account state', () {
    test('reads version and sends password metadata', () async {
      server.unary<GetVersionRequest, GetVersionReply>(
        service: 'GetVersion',
        method: 'GetVersion',
        request: GetVersionRequest.fromBuffer,
        response: GetVersionReply.new,
        handler: (call, request) => GetVersionReply(version: '1.11.0'),
      );
      expect(await client.getVersion(), '1.11.0');
      expect(server.lastCall('GetVersion').metadata,
          containsPair('password', 'secret'));
    });

    test('reports daemon connectivity', () async {
      server.unary<GetVersionRequest, GetVersionReply>(
        service: 'GetVersion',
        method: 'GetVersion',
        request: GetVersionRequest.fromBuffer,
        response: GetVersionReply.new,
        handler: (call, request) => GetVersionReply(version: '1.0.0'),
      );
      expect(await client.isConnectedToDaemon(), isTrue);

      await server.stop();
      expect(await client.isConnectedToDaemon(), isFalse);
    });

    test('reads account flags', () async {
      server.unary<AccountExistsRequest, AccountExistsReply>(
        service: 'Account',
        method: 'AccountExists',
        request: AccountExistsRequest.fromBuffer,
        response: AccountExistsReply.new,
        handler: (call, request) => AccountExistsReply(accountExists: true),
      );
      server.unary<IsAccountOpenRequest, IsAccountOpenReply>(
        service: 'Account',
        method: 'IsAccountOpen',
        request: IsAccountOpenRequest.fromBuffer,
        response: IsAccountOpenReply.new,
        handler: (call, request) => IsAccountOpenReply(isAccountOpen: true),
      );
      expect(await client.accountExists(), isTrue);
      expect(await client.isAccountOpen(), isTrue);
    });

    test('changePassword, closeAccount and deleteAccount', () async {
      server.unary<ChangePasswordRequest, ChangePasswordReply>(
        service: 'Account',
        method: 'ChangePassword',
        request: ChangePasswordRequest.fromBuffer,
        response: ChangePasswordReply.new,
        handler: (call, request) => ChangePasswordReply(),
      );
      server.unary<CloseAccountRequest, CloseAccountReply>(
        service: 'Account',
        method: 'CloseAccount',
        request: CloseAccountRequest.fromBuffer,
        response: CloseAccountReply.new,
        handler: (call, request) => CloseAccountReply(),
      );
      server.unary<DeleteAccountRequest, DeleteAccountReply>(
        service: 'Account',
        method: 'DeleteAccount',
        request: DeleteAccountRequest.fromBuffer,
        response: DeleteAccountReply.new,
        handler: (call, request) => DeleteAccountReply(),
      );

      await client.changePassword('old', 'new');
      await client.closeAccount();
      await client.deleteAccount();

      final change =
          server.lastCall('ChangePassword').request as ChangePasswordRequest;
      expect(change.oldPassword, 'old');
      expect(change.newPassword, 'new');
    });
  });

  group('create and open account', () {
    test('creates an account and waits for initialization', () async {
      setUpCreateAccount();
      setUpAppInitialized();

      await client.createAccount('account-pass');

      expect(
        (server.lastCall('CreateAccount').request as CreateAccountRequest)
            .password,
        'account-pass',
      );
      expect(server.callsFor('RegisterNotificationListener'), hasLength(1));
    });

    test('creates an account from a seed and restore height', () async {
      setUpCreateAccount();
      setUpAppInitialized();

      await client.createAccount(
        'account-pass',
        seed: 'word ' * 24,
        restoreHeight: 1234,
      );

      final request = server.lastCall('CreateAccountFromSeed').request
          as CreateAccountFromSeedRequest;
      expect(request.password, 'account-pass');
      expect(request.seed, 'word ' * 24);
      expect(request.restoreHeight, Int64(1234));
      expect(request.hasRestoreDate(), isFalse);
    });

    test('creates an account from a seed and restore date', () async {
      setUpCreateAccount();
      setUpAppInitialized();

      await client.createAccount(
        'account-pass',
        seed: 'seed words',
        restoreDate: '2020-01-02',
      );

      final request = server.lastCall('CreateAccountFromSeed').request
          as CreateAccountFromSeedRequest;
      expect(request.restoreDate, '2020-01-02');
      expect(request.hasRestoreHeight(), isFalse);
    });

    test('validates restore points before calling the daemon', () async {
      expect(
        () => client.createAccount('p', seed: '   '),
        throwsA(isA<HavenoError>()),
      );
      expect(
        () => client.createAccount('p', restoreHeight: 1),
        throwsA(isA<HavenoError>()),
      );
      expect(
        () => client.createAccount(
          'p',
          seed: 's',
          restoreHeight: 1,
          restoreDate: '2020-01-01',
        ),
        throwsA(isA<HavenoError>()),
      );
      expect(
        () => client.createAccount('p', seed: 's', restoreHeight: -1),
        throwsA(isA<HavenoError>()),
      );
      expect(
        () => client.createAccount(
          'p',
          seed: 's',
          restoreHeight: 9007199254740992,
        ),
        throwsA(isA<HavenoError>()),
      );
      expect(
        () => client.createAccount('p', seed: 's', restoreDate: '2020-1-2'),
        throwsA(isA<HavenoError>()),
      );
      expect(
        () => client.createAccount('p', seed: 's', restoreDate: '2999-01-01'),
        throwsA(isA<HavenoError>()),
      );
      expect(server.calls, isEmpty);
    });

    test('opens an account and waits for initialization', () async {
      server.unary<OpenAccountRequest, OpenAccountReply>(
        service: 'Account',
        method: 'OpenAccount',
        request: OpenAccountRequest.fromBuffer,
        response: OpenAccountReply.new,
        handler: (call, request) => OpenAccountReply(),
      );
      setUpAppInitialized();

      await client.openAccount('account-pass');

      expect(
        (server.lastCall('OpenAccount').request as OpenAccountRequest).password,
        'account-pass',
      );
    });

    test('awaitAppInitialized cleans up the listener when the check fails',
        () async {
      final controllers = <StreamController<NotificationMessage>>[];
      addTearDown(() async {
        for (final controller in controllers) {
          if (!controller.isClosed) await controller.close();
        }
      });
      server
          .streaming<RegisterNotificationListenerRequest, NotificationMessage>(
        service: 'Notifications',
        method: 'RegisterNotificationListener',
        request: RegisterNotificationListenerRequest.fromBuffer,
        response: NotificationMessage.new,
        handler: (call, request) {
          final controller = StreamController<NotificationMessage>();
          controllers.add(controller);
          return controller.stream;
        },
      );
      server.unary<SendNotificationRequest, SendNotificationReply>(
        service: 'Notifications',
        method: 'SendNotification',
        request: SendNotificationRequest.fromBuffer,
        response: SendNotificationReply.new,
        handler: (call, request) => SendNotificationReply(),
      );
      server.unary<IsAppInitializedRequest, IsAppInitializedReply>(
        service: 'Account',
        method: 'IsAppInitialized',
        request: IsAppInitializedRequest.fromBuffer,
        response: IsAppInitializedReply.new,
        handler: (call, request) => throw StateError('boom'),
      );

      await expectLater(
        client.awaitAppInitialized(),
        throwsA(isA<HavenoError>()),
      );
      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while (controllers.isEmpty && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      final cancelDeadline = DateTime.now().add(const Duration(seconds: 2));
      while (controllers.single.hasListener &&
          DateTime.now().isBefore(cancelDeadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(controllers.single.hasListener, isFalse);
      expect(server.callsFor('RegisterNotificationListener'), hasLength(1));
    });

    test('awaitAppInitialized resolves on APP_INITIALIZED notification',
        () async {
      final notifications = StreamController<NotificationMessage>();
      addTearDown(notifications.close);
      server
          .streaming<RegisterNotificationListenerRequest, NotificationMessage>(
        service: 'Notifications',
        method: 'RegisterNotificationListener',
        request: RegisterNotificationListenerRequest.fromBuffer,
        response: NotificationMessage.new,
        handler: (call, request) => notifications.stream,
      );
      server.unary<SendNotificationRequest, SendNotificationReply>(
        service: 'Notifications',
        method: 'SendNotification',
        request: SendNotificationRequest.fromBuffer,
        response: SendNotificationReply.new,
        handler: (call, request) => SendNotificationReply(),
      );
      server.unary<IsAppInitializedRequest, IsAppInitializedReply>(
        service: 'Account',
        method: 'IsAppInitialized',
        request: IsAppInitializedRequest.fromBuffer,
        response: IsAppInitializedReply.new,
        handler: (call, request) =>
            IsAppInitializedReply(isAppInitialized: false),
      );

      final future = client.awaitAppInitialized();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      notifications.add(
        NotificationMessage(
          type: NotificationMessage_NotificationType.APP_INITIALIZED,
        ),
      );
      await future.timeout(const Duration(seconds: 2));
    });
  });

  group('backup and restore', () {
    test('backupAccount streams chunks to the sink and counts bytes', () async {
      server.streaming<BackupAccountRequest, BackupAccountReply>(
        service: 'Account',
        method: 'BackupAccount',
        request: BackupAccountRequest.fromBuffer,
        response: BackupAccountReply.new,
        handler: (call, request) => Stream<BackupAccountReply>.fromIterable(
          <BackupAccountReply>[
            BackupAccountReply(zipBytes: <int>[1, 2, 3]),
            BackupAccountReply(zipBytes: <int>[4, 5]),
          ],
        ),
      );

      final sink = StreamController<List<int>>();
      final received = <int>[];
      final subscription = sink.stream.listen(received.addAll);
      addTearDown(() async {
        await subscription.cancel();
        await sink.close();
      });

      expect(await client.backupAccount(sink), 5);
      await Future<void>.delayed(Duration.zero);
      expect(received, <int>[1, 2, 3, 4, 5]);
    });

    test('rejects empty restore bytes', () async {
      expect(
        () => client.restoreAccount(Uint8List(0)),
        throwsA(isA<HavenoError>()),
      );
      expect(server.calls, isEmpty);
    });

    test('restoreAccount chunks large archives', () async {
      server.unary<RestoreAccountRequest, RestoreAccountReply>(
        service: 'Account',
        method: 'RestoreAccount',
        request: RestoreAccountRequest.fromBuffer,
        response: RestoreAccountReply.new,
        handler: (call, request) => RestoreAccountReply(),
      );

      final bytes = Uint8List(4000000 * 2 + 3);
      for (var i = 0; i < bytes.length; i++) {
        bytes[i] = i % 256;
      }
      await client.restoreAccount(bytes);

      final calls = server.callsFor('RestoreAccount');
      expect(calls, hasLength(3));
      final first = calls[0].request as RestoreAccountRequest;
      final second = calls[1].request as RestoreAccountRequest;
      final third = calls[2].request as RestoreAccountRequest;
      expect(first.offset, Int64.ZERO);
      expect(first.zipBytes, hasLength(4000000));
      expect(first.totalLength, Int64(bytes.length));
      expect(first.hasMore, isTrue);
      expect(second.offset, Int64(4000000));
      expect(second.hasMore, isTrue);
      expect(third.offset, Int64(8000000));
      expect(third.zipBytes, hasLength(3));
      expect(third.hasMore, isFalse);
      expect(third.zipBytes, <int>[0, 1, 2]);
    });

    test('restoreXmrWalletFromSeed sends seed and restore point', () async {
      server.unary<RestoreXmrWalletFromSeedRequest,
          RestoreXmrWalletFromSeedReply>(
        service: 'Account',
        method: 'RestoreXmrWalletFromSeed',
        request: RestoreXmrWalletFromSeedRequest.fromBuffer,
        response: RestoreXmrWalletFromSeedReply.new,
        handler: (call, request) => RestoreXmrWalletFromSeedReply(),
      );

      await client.restoreXmrWalletFromSeed(
        'seed words',
        restoreHeight: 42,
      );
      final request = server.lastCall('RestoreXmrWalletFromSeed').request
          as RestoreXmrWalletFromSeedRequest;
      expect(request.seed, 'seed words');
      expect(request.restoreHeight, Int64(42));

      expect(
        () => client.restoreXmrWalletFromSeed('  '),
        throwsA(isA<HavenoError>()),
      );
      expect(
        () => client.restoreXmrWalletFromSeed('s', restoreDate: 'bad'),
        throwsA(isA<HavenoError>()),
      );
    });
  });
}
