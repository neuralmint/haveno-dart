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

  group('Monero connections', () {
    test('adds string and structured connections', () async {
      server.unary<AddConnectionRequest, AddConnectionReply>(
        service: 'XmrConnections',
        method: 'AddConnection',
        request: AddConnectionRequest.fromBuffer,
        response: AddConnectionReply.new,
        handler: (call, request) => AddConnectionReply(),
      );

      await client.addMoneroConnection('http://node:18081');
      final first =
          server.lastCall('AddConnection').request as AddConnectionRequest;
      expect(first.connection.url, 'http://node:18081');
      expect(first.connection.hasUsername(), isFalse);

      await client.addMoneroConnection(
        UrlConnection(
          url: 'http://auth:18081',
          username: 'u',
          password: 'p',
          priority: 2,
        ),
      );
      final second =
          server.lastCall('AddConnection').request as AddConnectionRequest;
      expect(second.connection.username, 'u');
      expect(second.connection.priority, 2);
    });

    test('removes a connection by URL', () async {
      server.unary<RemoveConnectionRequest, RemoveConnectionReply>(
        service: 'XmrConnections',
        method: 'RemoveConnection',
        request: RemoveConnectionRequest.fromBuffer,
        response: RemoveConnectionReply.new,
        handler: (call, request) => RemoveConnectionReply(),
      );
      await client.removeMoneroConnection('http://node:18081');
      expect(
        (server.lastCall('RemoveConnection').request as RemoveConnectionRequest)
            .url,
        'http://node:18081',
      );
    });

    test('gets current connection or null', () async {
      var withConnection = true;
      server.unary<GetConnectionRequest, GetConnectionReply>(
        service: 'XmrConnections',
        method: 'GetConnection',
        request: GetConnectionRequest.fromBuffer,
        response: GetConnectionReply.new,
        handler: (call, request) => withConnection
            ? GetConnectionReply(
                connection: UrlConnection(url: 'http://node:18081'),
              )
            : GetConnectionReply(),
      );

      expect((await client.getMoneroConnection())?.url, 'http://node:18081');
      withConnection = false;
      expect(await client.getMoneroConnection(), isNull);
    });

    test('lists all connections', () async {
      server.unary<GetConnectionsRequest, GetConnectionsReply>(
        service: 'XmrConnections',
        method: 'GetConnections',
        request: GetConnectionsRequest.fromBuffer,
        response: GetConnectionsReply.new,
        handler: (call, request) => GetConnectionsReply(
          connections: <UrlConnection>[
            UrlConnection(url: 'http://a:1'),
            UrlConnection(url: 'http://b:2'),
          ],
        ),
      );
      final connections = await client.getMoneroConnections();
      expect(
          connections.map((c) => c.url), <String>['http://a:1', 'http://b:2']);
    });

    test('sets a URL, a connection, or null', () async {
      server.unary<SetConnectionRequest, SetConnectionReply>(
        service: 'XmrConnections',
        method: 'SetConnection',
        request: SetConnectionRequest.fromBuffer,
        response: SetConnectionReply.new,
        handler: (call, request) => SetConnectionReply(),
      );

      await client.setMoneroConnection('http://node:18081');
      var request =
          server.lastCall('SetConnection').request as SetConnectionRequest;
      expect(request.url, 'http://node:18081');
      expect(request.hasConnection(), isFalse);

      await client.setMoneroConnection(
        UrlConnection(url: 'http://node2:18081', priority: 1),
      );
      request =
          server.lastCall('SetConnection').request as SetConnectionRequest;
      expect(request.connection.url, 'http://node2:18081');
      expect(request.hasUrl(), isFalse);

      await client.setMoneroConnection();
      request =
          server.lastCall('SetConnection').request as SetConnectionRequest;
      expect(request.hasUrl(), isFalse);
      expect(request.hasConnection(), isFalse);

      expect(
        () => client.setMoneroConnection(42),
        throwsA(isA<HavenoError>()),
      );
    });

    test('checks, ranks and auto-switches connections', () async {
      server.unary<CheckConnectionRequest, CheckConnectionReply>(
        service: 'XmrConnections',
        method: 'CheckConnection',
        request: CheckConnectionRequest.fromBuffer,
        response: CheckConnectionReply.new,
        handler: (call, request) => CheckConnectionReply(
          connection: UrlConnection(
            url: 'http://checked:1',
            onlineStatus: UrlConnection_OnlineStatus.ONLINE,
          ),
        ),
      );
      server.unary<GetBestConnectionRequest, GetBestConnectionReply>(
        service: 'XmrConnections',
        method: 'GetBestConnection',
        request: GetBestConnectionRequest.fromBuffer,
        response: GetBestConnectionReply.new,
        handler: (call, request) => GetBestConnectionReply(
          connection: UrlConnection(url: 'http://best:1'),
        ),
      );
      server.unary<SetAutoSwitchRequest, SetAutoSwitchReply>(
        service: 'XmrConnections',
        method: 'SetAutoSwitch',
        request: SetAutoSwitchRequest.fromBuffer,
        response: SetAutoSwitchReply.new,
        handler: (call, request) => SetAutoSwitchReply(),
      );
      server.unary<GetAutoSwitchRequest, GetAutoSwitchReply>(
        service: 'XmrConnections',
        method: 'GetAutoSwitch',
        request: GetAutoSwitchRequest.fromBuffer,
        response: GetAutoSwitchReply.new,
        handler: (call, request) => GetAutoSwitchReply(autoSwitch: true),
      );

      expect((await client.checkMoneroConnection())?.url, 'http://checked:1');
      expect((await client.getBestConnection())?.url, 'http://best:1');
      await client.setAutoSwitch(true);
      expect(
        (server.lastCall('SetAutoSwitch').request as SetAutoSwitchRequest)
            .autoSwitch,
        isTrue,
      );
      expect(await client.getAutoSwitch(), isTrue);
    });

    test('isConnectedToMonero honors online and authentication state',
        () async {
      var connection = UrlConnection(
        onlineStatus: UrlConnection_OnlineStatus.ONLINE,
        authenticationStatus: UrlConnection_AuthenticationStatus.AUTHENTICATED,
      );
      server.unary<GetConnectionRequest, GetConnectionReply>(
        service: 'XmrConnections',
        method: 'GetConnection',
        request: GetConnectionRequest.fromBuffer,
        response: GetConnectionReply.new,
        handler: (call, request) => GetConnectionReply(connection: connection),
      );

      expect(await client.isConnectedToMonero(), isTrue);
      connection = UrlConnection(
        onlineStatus: UrlConnection_OnlineStatus.OFFLINE,
        authenticationStatus: UrlConnection_AuthenticationStatus.AUTHENTICATED,
      );
      expect(await client.isConnectedToMonero(), isFalse);
      connection = UrlConnection(
        onlineStatus: UrlConnection_OnlineStatus.ONLINE,
        authenticationStatus:
            UrlConnection_AuthenticationStatus.NOT_AUTHENTICATED,
      );
      expect(await client.isConnectedToMonero(), isFalse);
    });
  });

  group('local Monero node', () {
    test('reports node state and settings', () async {
      var hasSettings = true;
      server.unary<IsXmrNodeOnlineRequest, IsXmrNodeOnlineReply>(
        service: 'XmrNode',
        method: 'IsXmrNodeOnline',
        request: IsXmrNodeOnlineRequest.fromBuffer,
        response: IsXmrNodeOnlineReply.new,
        handler: (call, request) => IsXmrNodeOnlineReply(isRunning: true),
      );
      server.unary<GetXmrNodeSettingsRequest, GetXmrNodeSettingsReply>(
        service: 'XmrNode',
        method: 'GetXmrNodeSettings',
        request: GetXmrNodeSettingsRequest.fromBuffer,
        response: GetXmrNodeSettingsReply.new,
        handler: (call, request) => hasSettings
            ? GetXmrNodeSettingsReply(
                settings: XmrNodeSettings(
                  blockchainPath: '/chain',
                  startupFlags: <String>['--prune'],
                ),
              )
            : GetXmrNodeSettingsReply(),
      );

      expect(await client.isMoneroNodeOnline(), isTrue);
      final settings = await client.getMoneroNodeSettings();
      expect(settings?.blockchainPath, '/chain');
      expect(settings?.startupFlags, <String>['--prune']);
      hasSettings = false;
      expect(await client.getMoneroNodeSettings(), isNull);
    });

    test('starts and stops the node', () async {
      server.unary<StartXmrNodeRequest, StartXmrNodeReply>(
        service: 'XmrNode',
        method: 'StartXmrNode',
        request: StartXmrNodeRequest.fromBuffer,
        response: StartXmrNodeReply.new,
        handler: (call, request) => StartXmrNodeReply(),
      );
      server.unary<StopXmrNodeRequest, StopXmrNodeReply>(
        service: 'XmrNode',
        method: 'StopXmrNode',
        request: StopXmrNodeRequest.fromBuffer,
        response: StopXmrNodeReply.new,
        handler: (call, request) => StopXmrNodeReply(),
      );

      await client.startMoneroNode(
        XmrNodeSettings(blockchainPath: '/chain'),
      );
      expect(
        (server.lastCall('StartXmrNode').request as StartXmrNodeRequest)
            .settings
            .blockchainPath,
        '/chain',
      );
      await client.stopMoneroNode();
      expect(server.callsFor('StopXmrNode'), hasLength(1));
    });
  });

  group('dispute agents', () {
    test('registers and unregisters', () async {
      server.unary<RegisterDisputeAgentRequest, RegisterDisputeAgentReply>(
        service: 'DisputeAgents',
        method: 'RegisterDisputeAgent',
        request: RegisterDisputeAgentRequest.fromBuffer,
        response: RegisterDisputeAgentReply.new,
        handler: (call, request) => RegisterDisputeAgentReply(),
      );
      server.unary<UnregisterDisputeAgentRequest, UnregisterDisputeAgentReply>(
        service: 'DisputeAgents',
        method: 'UnregisterDisputeAgent',
        request: UnregisterDisputeAgentRequest.fromBuffer,
        response: UnregisterDisputeAgentReply.new,
        handler: (call, request) => UnregisterDisputeAgentReply(),
      );

      await client.registerDisputeAgent('mediator', 'key');
      final register = server.lastCall('RegisterDisputeAgent').request
          as RegisterDisputeAgentRequest;
      expect(register.disputeAgentType, 'mediator');
      expect(register.registrationKey, 'key');

      await client.unregisterDisputeAgent('mediator');
      expect(
        (server.lastCall('UnregisterDisputeAgent').request
                as UnregisterDisputeAgentRequest)
            .disputeAgentType,
        'mediator',
      );
    });
  });

  group('XMR wallet', () {
    test('reads heights and balances', () async {
      server.unary<GetWalletHeightRequest, GetWalletHeightReply>(
        service: 'Wallets',
        method: 'GetHeight',
        request: GetWalletHeightRequest.fromBuffer,
        response: GetWalletHeightReply.new,
        handler: (call, request) => GetWalletHeightReply(
          height: Int64(100),
          targetHeight: Int64(105),
        ),
      );
      server.unary<GetBalancesRequest, GetBalancesReply>(
        service: 'Wallets',
        method: 'GetBalances',
        request: GetBalancesRequest.fromBuffer,
        response: GetBalancesReply.new,
        handler: (call, request) => GetBalancesReply(
          balances: BalancesInfo(
            xmr: XmrBalanceInfo(
              balance: Int64(500),
              availableBalance: Int64(400),
              pendingBalance: Int64(100),
              reservedOfferBalance: Int64(50),
              reservedTradeBalance: Int64(25),
            ),
          ),
        ),
      );

      final heights = await client.getWalletHeights();
      expect(heights.height, Int64(100));
      expect(heights.targetHeight, Int64(105));
      final balances = await client.getBalances();
      expect(
        (server.lastCall('GetBalances').request as GetBalancesRequest)
            .currencyCode,
        'XMR',
      );
      expect(balances.balance, Int64(500));
      expect(balances.availableBalance, Int64(400));
      expect(balances.pendingBalance, Int64(100));
      expect(balances.reservedOfferBalance, Int64(50));
      expect(balances.reservedTradeBalance, Int64(25));
    });

    test('missing XMR balances is an error', () async {
      server.unary<GetBalancesRequest, GetBalancesReply>(
        service: 'Wallets',
        method: 'GetBalances',
        request: GetBalancesRequest.fromBuffer,
        response: GetBalancesReply.new,
        handler: (call, request) => GetBalancesReply(balances: BalancesInfo()),
      );
      expect(client.getBalances(), throwsA(isA<HavenoError>()));
    });

    test('reads seed, primary address and subaddress', () async {
      server.unary<GetXmrSeedRequest, GetXmrSeedReply>(
        service: 'Wallets',
        method: 'GetXmrSeed',
        request: GetXmrSeedRequest.fromBuffer,
        response: GetXmrSeedReply.new,
        handler: (call, request) => GetXmrSeedReply(seed: 'seed'),
      );
      server.unary<GetXmrPrimaryAddressRequest, GetXmrPrimaryAddressReply>(
        service: 'Wallets',
        method: 'GetXmrPrimaryAddress',
        request: GetXmrPrimaryAddressRequest.fromBuffer,
        response: GetXmrPrimaryAddressReply.new,
        handler: (call, request) =>
            GetXmrPrimaryAddressReply(primaryAddress: 'primary'),
      );
      server.unary<GetXmrNewSubaddressRequest, GetXmrNewSubaddressReply>(
        service: 'Wallets',
        method: 'GetXmrNewSubaddress',
        request: GetXmrNewSubaddressRequest.fromBuffer,
        response: GetXmrNewSubaddressReply.new,
        handler: (call, request) => GetXmrNewSubaddressReply(subaddress: 'sub'),
      );

      expect(await client.getXmrSeed(), 'seed');
      expect(await client.getXmrPrimaryAddress(), 'primary');
      expect(await client.getXmrNewSubaddress(), 'sub');
    });

    test('reads transactions and finds one by hash', () async {
      server.unary<GetXmrTxsRequest, GetXmrTxsReply>(
        service: 'Wallets',
        method: 'GetXmrTxs',
        request: GetXmrTxsRequest.fromBuffer,
        response: GetXmrTxsReply.new,
        handler: (call, request) => GetXmrTxsReply(
          txs: <XmrTx>[
            XmrTx(hash: 'aaa', height: Int64(1)),
            XmrTx(hash: 'bbb', height: Int64(2)),
          ],
        ),
      );

      final txs = await client.getXmrTxs();
      expect(txs.map((tx) => tx.hash), <String>['aaa', 'bbb']);
      expect((await client.getXmrTx('bbb'))?.height, Int64(2));
      expect(await client.getXmrTx('missing'), isNull);
    });

    test('creates, sweeps and relays transactions', () async {
      server.unary<CreateXmrTxRequest, CreateXmrTxReply>(
        service: 'Wallets',
        method: 'CreateXmrTx',
        request: CreateXmrTxRequest.fromBuffer,
        response: CreateXmrTxReply.new,
        handler: (call, request) => CreateXmrTxReply(
          tx: XmrTx(hash: 'created', metadata: 'meta'),
        ),
      );
      server.unary<CreateXmrSweepTxsRequest, CreateXmrSweepTxsReply>(
        service: 'Wallets',
        method: 'CreateXmrSweepTxs',
        request: CreateXmrSweepTxsRequest.fromBuffer,
        response: CreateXmrSweepTxsReply.new,
        handler: (call, request) => CreateXmrSweepTxsReply(
          txs: <XmrTx>[XmrTx(hash: 'sweep', metadata: 'sweep-meta')],
        ),
      );
      server.unary<RelayXmrTxsRequest, RelayXmrTxsReply>(
        service: 'Wallets',
        method: 'RelayXmrTxs',
        request: RelayXmrTxsRequest.fromBuffer,
        response: RelayXmrTxsReply.new,
        handler: (call, request) =>
            RelayXmrTxsReply(hashes: <String>['txhash']),
      );

      final destinations = <XmrDestination>[
        XmrDestination(address: 'addr', amount: '1000'),
      ];
      final tx = await client.createXmrTx(destinations);
      expect(tx.hash, 'created');
      expect(
        (server.lastCall('CreateXmrTx').request as CreateXmrTxRequest)
            .destinations
            .single
            .address,
        'addr',
      );

      final sweeps = await client.createXmrSweepTxs('sweep-addr');
      expect(sweeps.single.hash, 'sweep');
      expect(
        (server.lastCall('CreateXmrSweepTxs').request
                as CreateXmrSweepTxsRequest)
            .address,
        'sweep-addr',
      );

      expect(
        await client.relayXmrTxs(<String>['m1', 'm2']),
        <String>['txhash'],
      );
      expect(
        (server.lastCall('RelayXmrTxs').request as RelayXmrTxsRequest)
            .metadatas,
        <String>['m1', 'm2'],
      );
    });
  });
}
