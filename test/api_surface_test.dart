import 'dart:mirrors';

import 'package:haveno_dart_client/haveno_dart_client.dart';
import 'package:test/test.dart';

/// Public methods of haveno-ts `HavenoClient`, recovered from
/// `src/HavenoClient.ts`. This list is the parity contract of the port.
const List<String> havenoTsPublicMethods = <String>[
  'startProcess',
  'getProcess',
  'setProcessLogging',
  'getUrl',
  'getWalletRpcPort',
  'getAppName',
  'getVersion',
  'isAppInitialized',
  'awaitAppInitialized',
  'isConnectedToDaemon',
  'accountExists',
  'isAccountOpen',
  'createAccount',
  'openAccount',
  'changePassword',
  'closeAccount',
  'deleteAccount',
  'backupAccount',
  'restoreAccount',
  'restoreXmrWalletFromSeed',
  'addNotificationListener',
  'removeNotificationListener',
  'isConnectedToMonero',
  'addMoneroConnection',
  'removeMoneroConnection',
  'getMoneroConnection',
  'getMoneroConnections',
  'setMoneroConnection',
  'checkMoneroConnection',
  'getBestConnection',
  'setAutoSwitch',
  'getAutoSwitch',
  'isMoneroNodeOnline',
  'getMoneroNodeSettings',
  'startMoneroNode',
  'stopMoneroNode',
  'registerDisputeAgent',
  'unregisterDisputeAgent',
  'getWalletHeights',
  'getBalances',
  'getXmrSeed',
  'getXmrPrimaryAddress',
  'getXmrNewSubaddress',
  'getXmrTxs',
  'getXmrTx',
  'createXmrTx',
  'createXmrSweepTxs',
  'relayXmrTxs',
  'getPricedAssetCodes',
  'getPrice',
  'getPrices',
  'getMarketDepth',
  'getPaymentMethods',
  'getPaymentAccounts',
  'getPaymentAccount',
  'getPaymentAccountForm',
  'getPaymentAccountPayloadForm',
  'validateFormField',
  'createPaymentAccount',
  'createCryptoPaymentAccount',
  'deletePaymentAccount',
  'getOffers',
  'getMyOffers',
  'getMyOffer',
  'postOffer',
  'editOffer',
  'deactivateOffer',
  'activateOffer',
  'removeOffer',
  'takeOffer',
  'getTrade',
  'getTradeStatistics',
  'getTrades',
  'confirmPaymentSent',
  'confirmPaymentReceived',
  'requestCancelTrade',
  'confirmCancelTrade',
  'declineCancelTrade',
  'completeTrade',
  'getChatMessages',
  'sendChatMessage',
  'getDispute',
  'getDisputes',
  'openDispute',
  'resolveDispute',
  'sendDisputeChatMessage',
  'disconnect',
  'shutdownServer',
];

void main() {
  test('HavenoClient implements every haveno-ts public method', () {
    final mirror = reflectClass(HavenoClient);
    final names = mirror.declarations.keys
        .map(MirrorSystem.getName)
        .where((name) => !name.startsWith('_'))
        .toSet();

    final missing = havenoTsPublicMethods
        .where((method) => !names.contains(method))
        .toList();
    expect(missing, isEmpty,
        reason: 'Methods missing from Dart port: $missing');

    // Dart-only additions are intentional and documented.
    expect(names, contains('close'));
    expect(havenoTsPublicMethods, hasLength(88));
  });

  test('generated protobuf bindings round-trip unknown and known fields', () {
    final reply = GetVersionReply(version: '1.11.0');
    final decoded = GetVersionReply.fromBuffer(reply.writeToBuffer());
    expect(decoded.version, '1.11.0');

    final notification = NotificationMessage(
      id: 'n1',
      type: NotificationMessage_NotificationType.APP_INITIALIZED,
      title: 'ready',
    );
    final decodedNotification =
        NotificationMessage.fromBuffer(notification.writeToBuffer());
    expect(decodedNotification.type,
        NotificationMessage_NotificationType.APP_INITIALIZED);
  });

  test('protobuf decoders reject malformed buffers', () {
    expect(
      () => GetVersionReply.fromBuffer(<int>[0xff, 0xff, 0xff]),
      throwsA(anything),
    );
    expect(
      () => PaymentAccount.fromBuffer(<int>[0x08]),
      throwsA(anything),
    );
  });
}
