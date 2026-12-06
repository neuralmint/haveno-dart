// ignore_for_file: avoid_print

import 'package:haveno_dart_client/haveno_dart_client.dart';

/// Minimal example: connect to a local Haveno daemon, read state and disconnect.
///
/// Start a daemon with an API port, for example:
///   haveno-daemon --apiPort=8080 --apiPassword=apitest
Future<void> main() async {
  final client = HavenoClient('http://localhost:8080', 'apitest');
  try {
    print('Haveno version: ${await client.getVersion()}');
    print('Account exists: ${await client.accountExists()}');
    print('Account open: ${await client.isAccountOpen()}');

    if (await client.isAccountOpen()) {
      final balances = await client.getBalances();
      print(
          'Available XMR: ${HavenoUtils.atomicUnitsToXmr(balances.availableBalance)}');

      final paymentAccounts = await client.getPaymentAccounts();
      print('Payment accounts: ${paymentAccounts.length}');

      final offers = await client.getOffers('USD');
      print('USD offers: ${offers.length}');

      final myOffers = await client.getMyOffers(assetCode: 'USD');
      print('My USD offers: ${myOffers.length}');
    }
  } on HavenoError catch (error) {
    print('Haveno error: $error');
  } finally {
    await client.disconnect();
    await client.close();
  }
}
