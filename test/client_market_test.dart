import 'package:fixnum/fixnum.dart';
import 'package:grpc/grpc.dart';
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

  group('prices', () {
    test('reads all prices and asset codes', () async {
      server.unary<MarketPricesRequest, MarketPricesReply>(
        service: 'Price',
        method: 'GetMarketPrices',
        request: MarketPricesRequest.fromBuffer,
        response: MarketPricesReply.new,
        handler: (call, request) => MarketPricesReply(
          marketPrice: <MarketPriceInfo>[
            MarketPriceInfo(currencyCode: 'USD', price: 150),
            MarketPriceInfo(currencyCode: 'EUR', price: 140),
          ],
        ),
      );

      final prices = await client.getPrices();
      expect(prices, hasLength(2));
      expect(await client.getPricedAssetCodes(), <String>['USD', 'EUR']);
    });

    test('reads a single price and maps not found to null', () async {
      var mode = 'ok';
      server.unary<MarketPriceRequest, MarketPriceReply>(
        service: 'Price',
        method: 'GetMarketPrice',
        request: MarketPriceRequest.fromBuffer,
        response: MarketPriceReply.new,
        handler: (call, request) {
          switch (mode) {
            case 'ok':
              return MarketPriceReply(price: 12.5);
            case 'notFound':
              throw GrpcError.notFound('market price not found');
            case 'notAvailable':
              throw GrpcError.unavailable('market price not available');
            default:
              throw GrpcError.internal('boom');
          }
        },
      );

      expect(await client.getPrice('USD'), 12.5);
      expect(
        (server.lastCall('GetMarketPrice').request as MarketPriceRequest)
            .currencyCode,
        'USD',
      );
      mode = 'notFound';
      expect(await client.getPrice('USD'), isNull);
      mode = 'notAvailable';
      expect(await client.getPrice('USD'), isNull);
      mode = 'error';
      expect(
        () => client.getPrice('USD'),
        throwsA(isA<HavenoError>()
            .having((e) => e.code, 'code', StatusCode.internal)),
      );
    });

    test('reads market depth', () async {
      server.unary<MarketDepthRequest, MarketDepthReply>(
        service: 'Price',
        method: 'GetMarketDepth',
        request: MarketDepthRequest.fromBuffer,
        response: MarketDepthReply.new,
        handler: (call, request) => MarketDepthReply(
          marketDepth: MarketDepthInfo(
            currencyCode: 'USD',
            buyPrices: <double>[1, 2],
            buyDepth: <double>[3, 4],
            sellPrices: <double>[5, 6],
            sellDepth: <double>[7, 8],
          ),
        ),
      );

      final depth = await client.getMarketDepth('USD');
      expect(depth.currencyCode, 'USD');
      expect(depth.buyPrices, <double>[1, 2]);
      expect(depth.sellDepth, <double>[7, 8]);
      expect(
        (server.lastCall('GetMarketDepth').request as MarketDepthRequest)
            .currencyCode,
        'USD',
      );
    });
  });

  group('payment accounts', () {
    test('caches payment methods and filters by asset code', () async {
      server.unary<GetPaymentMethodsRequest, GetPaymentMethodsReply>(
        service: 'PaymentAccounts',
        method: 'GetPaymentMethods',
        request: GetPaymentMethodsRequest.fromBuffer,
        response: GetPaymentMethodsReply.new,
        handler: (call, request) => GetPaymentMethodsReply(
          paymentMethods: <PaymentMethod>[
            PaymentMethod(
              id: 'SEPA',
              supportedAssetCodes: <String>['EUR'],
            ),
            PaymentMethod(
              id: 'ZELLE',
              supportedAssetCodes: <String>['USD'],
            ),
            PaymentMethod(
              id: 'MULTI',
              supportedAssetCodes: <String>['EUR', 'USD'],
            ),
          ],
        ),
      );

      expect(await client.getPaymentMethods(), hasLength(3));
      expect(await client.getPaymentMethods(), hasLength(3));
      expect(server.callsFor('GetPaymentMethods'), hasLength(1));

      final eur = await client.getPaymentMethods('EUR');
      expect(eur.map((method) => method.id), <String>['SEPA', 'MULTI']);
      expect(await client.getPaymentMethods('GBP'), isEmpty);
    });

    test('reads accounts and finds one by id', () async {
      server.unary<GetPaymentAccountsRequest, GetPaymentAccountsReply>(
        service: 'PaymentAccounts',
        method: 'GetPaymentAccounts',
        request: GetPaymentAccountsRequest.fromBuffer,
        response: GetPaymentAccountsReply.new,
        handler: (call, request) => GetPaymentAccountsReply(
          paymentAccounts: <PaymentAccount>[
            PaymentAccount(id: 'a', accountName: 'Alice'),
            PaymentAccount(id: 'b', accountName: 'Bob'),
          ],
        ),
      );

      final accounts = await client.getPaymentAccounts();
      expect(accounts, hasLength(2));
      expect((await client.getPaymentAccount('b')).accountName, 'Bob');
      expect(
        () => client.getPaymentAccount('missing'),
        throwsA(isA<HavenoError>()),
      );
    });

    test('gets a form by method id and validates the id', () async {
      server.unary<GetPaymentAccountFormRequest, GetPaymentAccountFormReply>(
        service: 'PaymentAccounts',
        method: 'GetPaymentAccountForm',
        request: GetPaymentAccountFormRequest.fromBuffer,
        response: GetPaymentAccountFormReply.new,
        handler: (call, request) => GetPaymentAccountFormReply(
          paymentAccountForm: PaymentAccountForm(
            id: PaymentAccountForm_FormId.SEPA,
            fields: <PaymentAccountFormField>[
              PaymentAccountFormField(
                id: PaymentAccountFormField_FieldId.ACCOUNT_NAME,
              ),
            ],
          ),
        ),
      );

      final form = await client.getPaymentAccountForm('sepa');
      expect(form.id, PaymentAccountForm_FormId.SEPA);
      expect(
        (server.lastCall('GetPaymentAccountForm').request
                as GetPaymentAccountFormRequest)
            .paymentMethodId,
        'SEPA',
      );

      final enumForm =
          await client.getPaymentAccountForm(PaymentAccountForm_FormId.SEPA);
      expect(enumForm.id, PaymentAccountForm_FormId.SEPA);

      expect(
        () => client.getPaymentAccountForm('NOPE'),
        throwsA(isA<HavenoError>().having(
          (error) => error.message,
          'message',
          contains('Invalid payment method'),
        )),
      );
      expect(server.callsFor('GetPaymentAccountForm'), hasLength(2));
    });

    test('gets a form from a payment account payload', () async {
      server.unary<GetPaymentAccountFormRequest, GetPaymentAccountFormReply>(
        service: 'PaymentAccounts',
        method: 'GetPaymentAccountForm',
        request: GetPaymentAccountFormRequest.fromBuffer,
        response: GetPaymentAccountFormReply.new,
        handler: (call, request) => GetPaymentAccountFormReply(
          paymentAccountForm: PaymentAccountForm(
            id: PaymentAccountForm_FormId.SEPA,
          ),
        ),
      );

      final payload = PaymentAccountPayload(id: 'p', paymentMethodId: 'SEPA');
      await client.getPaymentAccountPayloadForm(payload);
      final request = server.lastCall('GetPaymentAccountForm').request
          as GetPaymentAccountFormRequest;
      expect(request.hasPaymentAccountPayload(), isTrue);
      expect(request.paymentAccountPayload.id, 'p');
      expect(request.hasPaymentMethodId(), isFalse);
    });

    test('validates form fields', () async {
      server.unary<ValidateFormFieldRequest, ValidateFormFieldReply>(
        service: 'PaymentAccounts',
        method: 'ValidateFormField',
        request: ValidateFormFieldRequest.fromBuffer,
        response: ValidateFormFieldReply.new,
        handler: (call, request) => ValidateFormFieldReply(),
      );

      final form = PaymentAccountForm(
        fields: <PaymentAccountFormField>[
          PaymentAccountFormField(
            id: PaymentAccountFormField_FieldId.IBAN,
            value: 'DE123',
          ),
        ],
      );
      await client.validateFormField(
        form,
        PaymentAccountFormField_FieldId.IBAN,
        'DE123',
      );
      final request = server.lastCall('ValidateFormField').request
          as ValidateFormFieldRequest;
      expect(request.form.fields.single.value, 'DE123');
      expect(request.fieldId, PaymentAccountFormField_FieldId.IBAN);
      expect(request.value, 'DE123');
    });

    test('creates fiat and crypto accounts and deletes accounts', () async {
      server.unary<CreatePaymentAccountRequest, CreatePaymentAccountReply>(
        service: 'PaymentAccounts',
        method: 'CreatePaymentAccount',
        request: CreatePaymentAccountRequest.fromBuffer,
        response: CreatePaymentAccountReply.new,
        handler: (call, request) => CreatePaymentAccountReply(
          paymentAccount: PaymentAccount(id: 'new'),
        ),
      );
      server.unary<CreateCryptoCurrencyPaymentAccountRequest,
          CreateCryptoCurrencyPaymentAccountReply>(
        service: 'PaymentAccounts',
        method: 'CreateCryptoCurrencyPaymentAccount',
        request: CreateCryptoCurrencyPaymentAccountRequest.fromBuffer,
        response: CreateCryptoCurrencyPaymentAccountReply.new,
        handler: (call, request) => CreateCryptoCurrencyPaymentAccountReply(
          paymentAccount: PaymentAccount(id: 'crypto'),
        ),
      );
      server.unary<DeletePaymentAccountRequest, DeletePaymentAccountReply>(
        service: 'PaymentAccounts',
        method: 'DeletePaymentAccount',
        request: DeletePaymentAccountRequest.fromBuffer,
        response: DeletePaymentAccountReply.new,
        handler: (call, request) => DeletePaymentAccountReply(),
      );

      final created = await client.createPaymentAccount(
        PaymentAccountForm(id: PaymentAccountForm_FormId.SEPA),
      );
      expect(created.id, 'new');

      final crypto =
          await client.createCryptoPaymentAccount('My BTC', 'BTC', 'bc1addr');
      expect(crypto.id, 'crypto');
      var request = server
          .lastCall('CreateCryptoCurrencyPaymentAccount')
          .request as CreateCryptoCurrencyPaymentAccountRequest;
      expect(request.accountName, 'My BTC');
      expect(request.currencyCode, 'BTC');
      expect(request.address, 'bc1addr');
      expect(request.hasTradeInstant(), isFalse);

      await client.createCryptoPaymentAccount(
        'Instant',
        'BTC',
        'addr',
        instant: true,
      );
      request = server.lastCall('CreateCryptoCurrencyPaymentAccount').request
          as CreateCryptoCurrencyPaymentAccountRequest;
      expect(request.tradeInstant, isTrue);

      await client.deletePaymentAccount('acct');
      expect(
        (server.lastCall('DeletePaymentAccount').request
                as DeletePaymentAccountRequest)
            .paymentAccountId,
        'acct',
      );
    });
  });

  group('offers', () {
    test('gets offers in both directions when unspecified', () async {
      server.unary<GetOffersRequest, GetOffersReply>(
        service: 'Offers',
        method: 'GetOffers',
        request: GetOffersRequest.fromBuffer,
        response: GetOffersReply.new,
        handler: (call, request) => GetOffersReply(
          offers: <OfferInfo>[
            OfferInfo(
              id: '${request.direction}-offer',
              direction: request.direction,
            ),
          ],
        ),
      );

      final offers = await client.getOffers('USD');
      expect(
        offers.map((offer) => offer.id),
        <String>['buy-offer', 'sell-offer'],
      );
      final calls = server.callsFor('GetOffers');
      expect(calls, hasLength(2));
      expect(
        (calls[0].request as GetOffersRequest).direction,
        'buy',
      );
      expect((calls[0].request as GetOffersRequest).currencyCode, 'USD');
      expect((calls[1].request as GetOffersRequest).direction, 'sell');
    });

    test('gets offers in a specific direction', () async {
      server.unary<GetOffersRequest, GetOffersReply>(
        service: 'Offers',
        method: 'GetOffers',
        request: GetOffersRequest.fromBuffer,
        response: GetOffersReply.new,
        handler: (call, request) =>
            GetOffersReply(offers: <OfferInfo>[OfferInfo(id: 'one')]),
      );

      expect(
        await client.getOffers('EUR', OfferDirection.SELL),
        hasLength(1),
      );
      expect(server.callsFor('GetOffers'), hasLength(1));
      expect(
        (server.lastCall('GetOffers').request as GetOffersRequest).direction,
        'sell',
      );
    });

    test('gets my offers with filters', () async {
      server.unary<GetMyOffersRequest, GetMyOffersReply>(
        service: 'Offers',
        method: 'GetMyOffers',
        request: GetMyOffersRequest.fromBuffer,
        response: GetMyOffersReply.new,
        handler: (call, request) =>
            GetMyOffersReply(offers: <OfferInfo>[OfferInfo(id: 'mine')]),
      );

      await client.getMyOffers();
      var request =
          server.lastCall('GetMyOffers').request as GetMyOffersRequest;
      expect(request.hasCurrencyCode(), isFalse);
      expect(request.hasDirection(), isFalse);

      await client.getMyOffers(
        assetCode: 'USD',
        direction: OfferDirection.SELL,
      );
      request = server.lastCall('GetMyOffers').request as GetMyOffersRequest;
      expect(request.currencyCode, 'USD');
      expect(request.direction, 'sell');
    });

    test('gets my offer and handles missing reply', () async {
      var present = true;
      server.unary<GetMyOfferRequest, GetMyOfferReply>(
        service: 'Offers',
        method: 'GetMyOffer',
        request: GetMyOfferRequest.fromBuffer,
        response: GetMyOfferReply.new,
        handler: (call, request) => present
            ? GetMyOfferReply(offer: OfferInfo(id: 'mine'))
            : GetMyOfferReply(),
      );

      expect((await client.getMyOffer('mine')).id, 'mine');
      expect(
        (server.lastCall('GetMyOffer').request as GetMyOfferRequest).id,
        'mine',
      );
      present = false;
      expect(() => client.getMyOffer('x'), throwsA(isA<HavenoError>()));
    });

    test('posts an offer with the full configuration', () async {
      server.unary<PostOfferRequest, PostOfferReply>(
        service: 'Offers',
        method: 'PostOffer',
        request: PostOfferRequest.fromBuffer,
        response: PostOfferReply.new,
        handler: (call, request) =>
            PostOfferReply(offer: OfferInfo(id: 'posted')),
      );

      final offer = await client.postOffer(
        PostOfferConfig(
          direction: OfferDirection.SELL,
          amount: BigInt.from(2000000000000),
          minAmount: BigInt.from(1000000000000),
          assetCode: 'USD',
          paymentAccountId: 'acct',
          securityDepositPct: 10,
          price: 150.5,
          marketPriceMarginPct: 1.5,
          triggerPrice: 200,
          reserveExactAmount: true,
          isPrivateOffer: true,
          buyerAsTakerWithoutDeposit: true,
          requireSignedTaker: true,
          extraInfo: 'hello',
          sourceOfferId: 'source',
        ),
      );
      expect(offer.id, 'posted');

      final request = server.lastCall('PostOffer').request as PostOfferRequest;
      expect(request.direction, 'sell');
      expect(request.amount, Int64(2000000000000));
      expect(request.minAmount, Int64(1000000000000));
      expect(request.currencyCode, 'USD');
      expect(request.paymentAccountId, 'acct');
      expect(request.securityDepositPct, 10);
      expect(request.price, '150.5');
      expect(request.useMarketBasedPrice, isFalse);
      expect(request.marketPriceMarginPct, 1.5);
      expect(request.triggerPrice, '200');
      expect(request.reserveExactAmount, isTrue);
      expect(request.isPrivateOffer, isTrue);
      expect(request.buyerAsTakerWithoutDeposit, isTrue);
      expect(request.requireSignedTaker, isTrue);
      expect(request.extraInfo, 'hello');
      expect(request.sourceOfferId, 'source');
    });

    test('postOffer defaults to market price and amount as minimum', () async {
      server.unary<PostOfferRequest, PostOfferReply>(
        service: 'Offers',
        method: 'PostOffer',
        request: PostOfferRequest.fromBuffer,
        response: PostOfferReply.new,
        handler: (call, request) =>
            PostOfferReply(offer: OfferInfo(id: 'posted')),
      );

      await client.postOffer(
        PostOfferConfig(
          amount: BigInt.from(7),
          assetCode: 'EUR',
        ),
      );
      final request = server.lastCall('PostOffer').request as PostOfferRequest;
      expect(request.useMarketBasedPrice, isTrue);
      expect(request.hasPrice(), isFalse);
      expect(request.minAmount, Int64(7));
      expect(request.direction, isEmpty);
      expect(request.reserveExactAmount, isFalse);
      expect(request.isPrivateOffer, isFalse);
    });

    test('missing posted offer is an error', () async {
      server.unary<PostOfferRequest, PostOfferReply>(
        service: 'Offers',
        method: 'PostOffer',
        request: PostOfferRequest.fromBuffer,
        response: PostOfferReply.new,
        handler: (call, request) => PostOfferReply(),
      );
      expect(
        () => client.postOffer(const PostOfferConfig()),
        throwsA(isA<HavenoError>()),
      );
    });

    test('edits an offer', () async {
      server.unary<EditOfferRequest, EditOfferReply>(
        service: 'Offers',
        method: 'EditOffer',
        request: EditOfferRequest.fromBuffer,
        response: EditOfferReply.new,
        handler: (call, request) =>
            EditOfferReply(offer: OfferInfo(id: request.offerId)),
      );

      final edited = await client.editOffer(
        const EditOfferConfig(
          offerId: 'offer1',
          assetCode: 'USD',
          paymentAccountId: 'acct',
          price: 99.5,
          marketPriceMarginPct: 2,
          triggerPrice: 120,
          extraInfo: 'note',
        ),
      );
      expect(edited.id, 'offer1');
      var request = server.lastCall('EditOffer').request as EditOfferRequest;
      expect(request.offerId, 'offer1');
      expect(request.currencyCode, 'USD');
      expect(request.paymentAccountId, 'acct');
      expect(request.price, '99.5');
      expect(request.useMarketBasedPrice, isFalse);
      expect(request.marketPriceMarginPct, 2);
      expect(request.triggerPrice, '120');
      expect(request.extraInfo, 'note');

      await client.editOffer(const EditOfferConfig(offerId: 'offer2'));
      request = server.lastCall('EditOffer').request as EditOfferRequest;
      expect(request.useMarketBasedPrice, isTrue);
      expect(request.hasPrice(), isFalse);
      expect(request.marketPriceMarginPct, 0);
      expect(request.extraInfo, isEmpty);
    });

    test('deactivates, activates and removes offers', () async {
      server.unary<DeactivateOfferRequest, DeactivateOfferReply>(
        service: 'Offers',
        method: 'DeactivateOffer',
        request: DeactivateOfferRequest.fromBuffer,
        response: DeactivateOfferReply.new,
        handler: (call, request) => DeactivateOfferReply(),
      );
      server.unary<ActivateOfferRequest, ActivateOfferReply>(
        service: 'Offers',
        method: 'ActivateOffer',
        request: ActivateOfferRequest.fromBuffer,
        response: ActivateOfferReply.new,
        handler: (call, request) => ActivateOfferReply(),
      );
      server.unary<CancelOfferRequest, CancelOfferReply>(
        service: 'Offers',
        method: 'CancelOffer',
        request: CancelOfferRequest.fromBuffer,
        response: CancelOfferReply.new,
        handler: (call, request) => CancelOfferReply(),
      );

      await client.deactivateOffer('o');
      await client.activateOffer('o');
      await client.removeOffer('o');
      expect(
        (server.lastCall('DeactivateOffer').request as DeactivateOfferRequest)
            .offerId,
        'o',
      );
      expect(
        (server.lastCall('ActivateOffer').request as ActivateOfferRequest)
            .offerId,
        'o',
      );
      expect(
        (server.lastCall('CancelOffer').request as CancelOfferRequest).id,
        'o',
      );
    });
  });

  group('trade statistics', () {
    test('reads trade statistics', () async {
      server.unary<GetTradeStatisticsRequest, GetTradeStatisticsReply>(
        service: 'GetTradeStatistics',
        method: 'GetTradeStatistics',
        request: GetTradeStatisticsRequest.fromBuffer,
        response: GetTradeStatisticsReply.new,
        handler: (call, request) => GetTradeStatisticsReply(
          tradeStatistics: <TradeStatistics3>[
            TradeStatistics3(currency: 'USD'),
          ],
        ),
      );

      final stats = await client.getTradeStatistics();
      expect(stats, hasLength(1));
      expect(stats.single.currency, 'USD');
    });
  });
}
