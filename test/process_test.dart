import 'dart:io';

import 'package:haveno_dart_client/haveno_dart_client.dart';
import 'package:test/test.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('haveno_dart_process_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  Future<String> writeScript(String name, String body) async {
    final file = File('${tempDir.path}/$name');
    await file.writeAsString('#!/bin/sh\n$body\n');
    final result = await Process.run('chmod', <String>['+x', file.path]);
    expect(result.exitCode, 0);
    return file.path;
  }

  test('starts a process and parses daemon metadata', () async {
    final script = await writeScript(
      'haveno.sh',
      'echo "[HavenoDaemonMain] Application fully initialized"\nsleep 10',
    );
    final client = await HavenoClient.startProcess(
      tempDir.path,
      <String>[
        script,
        '--apiPassword',
        'pw',
        '--appName',
        'myapp',
        '--walletRpcBindPort',
        '18082',
      ],
      'http://127.0.0.1:1234',
      false,
    );
    addTearDown(() async {
      client.getProcess()?.kill(ProcessSignal.sigkill);
      await client.close();
    });

    expect(client.getUrl(), 'http://127.0.0.1:1234');
    expect(client.getAppName(), 'myapp');
    expect(client.getWalletRpcPort(), 18082);
    expect(client.getProcess(), isNotNull);
    expect(client.processLogging, isFalse);
    client.setProcessLogging(true);
    expect(client.processLogging, isTrue);
  });

  test('rejects a missing api password', () async {
    final script = await writeScript(
      'no_password.sh',
      'echo "[HavenoDaemonMain] Application fully initialized"\nsleep 10',
    );
    await expectLater(
      HavenoClient.startProcess(
        tempDir.path,
        <String>[script],
        'http://127.0.0.1:1234',
        false,
      ),
      throwsA(isA<HavenoError>().having(
        (e) => e.message,
        'message',
        contains('API password'),
      )),
    );
  });

  test('rejects a daemon startup error line', () async {
    final script = await writeScript(
      'error.sh',
      'echo "[HavenoDaemonMain] ERROR cannot open wallet"\nexit 1',
    );
    await expectLater(
      HavenoClient.startProcess(
        tempDir.path,
        <String>[script, '--apiPassword', 'pw'],
        'http://127.0.0.1:1234',
        false,
      ),
      throwsA(isA<HavenoError>().having(
        (e) => e.message,
        'message',
        contains('cannot open wallet'),
      )),
    );
  });

  test('rejects a process that exits before initialization', () async {
    final script = await writeScript('exit.sh', 'exit 3');
    await expectLater(
      HavenoClient.startProcess(
        tempDir.path,
        <String>[script, '--apiPassword', 'pw'],
        'http://127.0.0.1:1234',
        false,
      ),
      throwsA(isA<HavenoError>().having(
        (e) => e.message,
        'message',
        contains('exit code 3'),
      )),
    );
  });

  test('rejects a nonexistent binary', () async {
    await expectLater(
      HavenoClient.startProcess(
        tempDir.path,
        <String>['${tempDir.path}/missing', '--apiPassword', 'pw'],
        'http://127.0.0.1:1234',
        false,
      ),
      throwsA(isA<HavenoError>().having(
        (e) => e.message,
        'message',
        contains('does not exist'),
      )),
    );
  });

  test('HavenoUtils.kill terminates a live process', () async {
    final process = await Process.start('sleep', <String>['30']);
    final started = DateTime.now();
    await HavenoUtils.kill(process);
    await process.exitCode.timeout(const Duration(seconds: 5));
    expect(DateTime.now().difference(started),
        lessThan(const Duration(seconds: 5)));
  });

  test('shutdownServer tolerates a missing process', () async {
    final script = await writeScript(
      'shutdown.sh',
      'echo "[HavenoDaemonMain] Application fully initialized"\nsleep 10',
    );
    final client = await HavenoClient.startProcess(
      tempDir.path,
      <String>[script, '--apiPassword', 'pw'],
      'http://127.0.0.1:1',
      false,
    );
    addTearDown(() async {
      client.getProcess()?.kill(ProcessSignal.sigkill);
      await client.close();
    });
    // The shutdown RPC goes to a closed port; the process must still be
    // terminated by the fallback path without throwing.
    await client.shutdownServer();
  });
}
