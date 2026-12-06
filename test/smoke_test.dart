import 'package:haveno_dart_client/haveno_dart_client.dart';
import 'package:test/test.dart';

import 'support/fake_daemon.dart';

void main() {
  test('getVersion talks to the fake daemon', () async {
    final server = await FakeDaemon.start();
    final client = clientFor(server);
    addTearDown(client.close);
    addTearDown(server.stop);
    server.unary<GetVersionRequest, GetVersionReply>(
      service: 'GetVersion',
      method: 'GetVersion',
      request: GetVersionRequest.fromBuffer,
      response: GetVersionReply.new,
      handler: (call, request) => GetVersionReply(version: '1.2.3'),
    );
    expect(await client.getVersion(), '1.2.3');
    expect(server.lastCall('GetVersion').metadata?['password'], 'secret');
  });
}
