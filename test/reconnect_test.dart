import 'package:haveno_dart_client/haveno_dart_client.dart';
import 'package:test/test.dart';

import 'support/fake_daemon.dart';

void main() {
  test('client reconnects after the daemon restarts on the same port',
      () async {
    final first = await FakeDaemon.start();
    final port = first.port;
    final client = HavenoClient(
      'http://127.0.0.1:$port',
      'secret',
      connectTimeout: const Duration(seconds: 2),
      callTimeout: const Duration(seconds: 2),
      notificationRegistrationDelay: Duration.zero,
    );
    addTearDown(client.close);

    void serveVersion(FakeDaemon daemon, String version) {
      daemon.unary<GetVersionRequest, GetVersionReply>(
        service: 'GetVersion',
        method: 'GetVersion',
        request: GetVersionRequest.fromBuffer,
        response: GetVersionReply.new,
        handler: (call, request) => GetVersionReply(version: version),
      );
    }

    serveVersion(first, '1.0.0');
    expect(await client.getVersion(), '1.0.0');

    await first.stop();
    await expectLater(client.getVersion(), throwsA(isA<HavenoError>()));

    final second = await FakeDaemon.start(port: port);
    addTearDown(second.stop);
    serveVersion(second, '1.1.0');

    // The channel reconnects lazily; allow a few attempts.
    String? version;
    for (var i = 0; i < 40 && version == null; i++) {
      try {
        version = await client.getVersion();
      } on HavenoError {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    expect(version, '1.1.0');
  });
}
