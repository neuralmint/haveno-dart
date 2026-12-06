import 'dart:async';

import 'package:haveno_dart_client/haveno_dart_client.dart';
import 'package:test/test.dart';

import 'support/fake_daemon.dart';

Future<void> waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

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

  /// Registers the notification stream and keep-alive RPC, returning a list of
  /// stream controllers, one per connection attempt.
  List<StreamController<NotificationMessage>> setUpNotifications() {
    final controllers = <StreamController<NotificationMessage>>[];
    addTearDown(() async {
      for (final controller in controllers) {
        if (!controller.isClosed) await controller.close();
      }
    });
    server.streaming<RegisterNotificationListenerRequest, NotificationMessage>(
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
    return controllers;
  }

  test('delivers notifications to every listener', () async {
    final controllers = setUpNotifications();
    final first = <NotificationMessage>[];
    final second = <NotificationMessage>[];
    await client.addNotificationListener(first.add);
    await client.addNotificationListener(second.add);
    await waitUntil(() => controllers.isNotEmpty);
    expect(controllers, hasLength(1));

    controllers.single.add(
      NotificationMessage(
        id: 'n1',
        type: NotificationMessage_NotificationType.TRADE_UPDATE,
        title: 'trade',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(first.single.id, 'n1');
    expect(second.single.id, 'n1');
    expect(
      first.single.type,
      NotificationMessage_NotificationType.TRADE_UPDATE,
    );

    await client.disconnect();
    expect(server.callsFor('RegisterNotificationListener'), hasLength(1));
  });

  test('removing a listener keeps the stream for the remaining listener',
      () async {
    final controllers = setUpNotifications();
    final received = <NotificationMessage>[];
    void listener(NotificationMessage notification) =>
        received.add(notification);
    await client.addNotificationListener(listener);
    await client.addNotificationListener((_) {});
    await waitUntil(() => controllers.isNotEmpty);

    await client.removeNotificationListener(listener);
    controllers.single.add(
      NotificationMessage(
        type: NotificationMessage_NotificationType.KEEP_ALIVE,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(received, isEmpty);
    expect(server.callsFor('RegisterNotificationListener'), hasLength(1));
  });

  test('removing the last listener cancels the stream and keep-alive',
      () async {
    final controllers = setUpNotifications();
    void listener(NotificationMessage _) {}
    await client.addNotificationListener(listener);
    await waitUntil(() => controllers.isNotEmpty);
    final sendsBefore = server.callsFor('SendNotification').length;

    await client.removeNotificationListener(listener);
    await Future<void>.delayed(const Duration(milliseconds: 120));

    expect(controllers.single.hasListener, isFalse);
    expect(server.callsFor('SendNotification').length, sendsBefore);
    expect(server.callsFor('RegisterNotificationListener'), hasLength(1));
  });

  test('sends keep-alive notifications periodically', () async {
    final controllers = setUpNotifications();
    await client.addNotificationListener((_) {});
    await waitUntil(() => controllers.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 150));

    final keepAlives = server
        .callsFor('SendNotification')
        .map((call) => call.request as SendNotificationRequest)
        .where((request) =>
            request.notification.type ==
            NotificationMessage_NotificationType.KEEP_ALIVE)
        .toList();
    expect(keepAlives, isNotEmpty);
    expect(keepAlives.last.notification.timestamp.toInt(), greaterThan(0));
  });

  test('removing an unregistered listener is an error', () async {
    expect(
      () => client.removeNotificationListener((_) {}),
      throwsA(isA<HavenoError>()),
    );
  });

  test('reconnects the notification stream after an error', () async {
    final controllers = setUpNotifications();
    final received = <NotificationMessage>[];
    await client.addNotificationListener(received.add);
    await waitUntil(() => controllers.isNotEmpty);

    controllers.first.addError(StateError('stream reset'));
    await waitUntil(() => controllers.length >= 2);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(
      server.callsFor('RegisterNotificationListener').length,
      greaterThanOrEqualTo(2),
    );
    expect(controllers.length, greaterThanOrEqualTo(2));

    controllers.last.add(
      NotificationMessage(
        type: NotificationMessage_NotificationType.CHAT_MESSAGE,
        message: 'after reconnect',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(received.last.message, 'after reconnect');
  });

  test('disconnect removes all listeners', () async {
    final controllers = setUpNotifications();
    await client.addNotificationListener((_) {});
    await client.addNotificationListener((_) {});
    await waitUntil(() => controllers.isNotEmpty);
    await client.disconnect();
    await waitUntil(() => !controllers.single.hasListener);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(server.callsFor('RegisterNotificationListener'), hasLength(1));
  });

  test('close is idempotent and shuts down an owned channel', () async {
    await client.close();
    await client.close();
    await expectLater(
      client.getVersion(),
      throwsA(isA<HavenoError>()),
    );
  });
}
