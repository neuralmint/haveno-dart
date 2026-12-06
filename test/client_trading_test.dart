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

  group('trades', () {
    test('reads a trade by id', () async {
      server.unary<GetTradeRequest, GetTradeReply>(
        service: 'Trades',
        method: 'GetTrade',
        request: GetTradeRequest.fromBuffer,
        response: GetTradeReply.new,
        handler: (call, request) =>
            GetTradeReply(trade: TradeInfo(tradeId: request.tradeId)),
      );

      final trade = await client.getTrade('trade-1');
      expect(trade.tradeId, 'trade-1');
      expect(
        (server.lastCall('GetTrade').request as GetTradeRequest).tradeId,
        'trade-1',
      );
    });

    test('missing trade is an error', () async {
      server.unary<GetTradeRequest, GetTradeReply>(
        service: 'Trades',
        method: 'GetTrade',
        request: GetTradeRequest.fromBuffer,
        response: GetTradeReply.new,
        handler: (call, request) => GetTradeReply(),
      );
      expect(() => client.getTrade('x'), throwsA(isA<HavenoError>()));
    });

    test('lists trades with and without a category', () async {
      server.unary<GetTradesRequest, GetTradesReply>(
        service: 'Trades',
        method: 'GetTrades',
        request: GetTradesRequest.fromBuffer,
        response: GetTradesReply.new,
        handler: (call, request) => GetTradesReply(
          trades: <TradeInfo>[
            TradeInfo(
              tradeId: 'trade-${request.category.name}',
            ),
          ],
        ),
      );

      expect((await client.getTrades()).single.tradeId, 'trade-OPEN');
      var request = server.lastCall('GetTrades').request as GetTradesRequest;
      expect(request.hasCategory(), isFalse);

      final closed = await client.getTrades(GetTradesRequest_Category.CLOSED);
      expect(closed.single.tradeId, 'trade-CLOSED');
      request = server.lastCall('GetTrades').request as GetTradesRequest;
      expect(request.category, GetTradesRequest_Category.CLOSED);
    });

    test('takes an offer', () async {
      server.unary<TakeOfferRequest, TakeOfferReply>(
        service: 'Trades',
        method: 'TakeOffer',
        request: TakeOfferRequest.fromBuffer,
        response: TakeOfferReply.new,
        handler: (call, request) =>
            TakeOfferReply(trade: TradeInfo(tradeId: 'taken')),
      );

      final trade = await client.takeOffer(
        'offer-1',
        'account-1',
        amount: BigInt.from(123),
        challenge: 'secret',
      );
      expect(trade.tradeId, 'taken');

      final request = server.lastCall('TakeOffer').request as TakeOfferRequest;
      expect(request.offerId, 'offer-1');
      expect(request.paymentAccountId, 'account-1');
      expect(request.amount, Int64(123));
      expect(request.challenge, 'secret');

      await client.takeOffer('offer-2', 'account-2');
      final defaults = server.lastCall('TakeOffer').request as TakeOfferRequest;
      expect(defaults.hasAmount(), isFalse);
      expect(defaults.hasChallenge(), isFalse);
    });

    test('takeOffer failure surfaces availability result and description',
        () async {
      server.unary<TakeOfferRequest, TakeOfferReply>(
        service: 'Trades',
        method: 'TakeOffer',
        request: TakeOfferRequest.fromBuffer,
        response: TakeOfferReply.new,
        handler: (call, request) => TakeOfferReply(
          failureReason: AvailabilityResultWithDescription(
            availabilityResult: AvailabilityResult.OFFER_TAKEN,
            description: 'offer was already taken',
          ),
        ),
      );

      await expectLater(
        client.takeOffer('offer', 'account'),
        throwsA(
          isA<HavenoError>()
              .having((e) => e.message, 'message', 'offer was already taken')
              .having(
                  (e) => e.code, 'code', AvailabilityResult.OFFER_TAKEN.value),
        ),
      );
    });

    test('confirms payments and completes a trade', () async {
      server.unary<ConfirmPaymentSentRequest, ConfirmPaymentSentReply>(
        service: 'Trades',
        method: 'ConfirmPaymentSent',
        request: ConfirmPaymentSentRequest.fromBuffer,
        response: ConfirmPaymentSentReply.new,
        handler: (call, request) => ConfirmPaymentSentReply(),
      );
      server.unary<ConfirmPaymentReceivedRequest, ConfirmPaymentReceivedReply>(
        service: 'Trades',
        method: 'ConfirmPaymentReceived',
        request: ConfirmPaymentReceivedRequest.fromBuffer,
        response: ConfirmPaymentReceivedReply.new,
        handler: (call, request) => ConfirmPaymentReceivedReply(),
      );
      server.unary<CompleteTradeRequest, CompleteTradeReply>(
        service: 'Trades',
        method: 'CompleteTrade',
        request: CompleteTradeRequest.fromBuffer,
        response: CompleteTradeReply.new,
        handler: (call, request) => CompleteTradeReply(),
      );

      await client.confirmPaymentSent('t');
      await client.confirmPaymentReceived('t');
      await client.completeTrade('t');
      expect(
        (server.lastCall('ConfirmPaymentSent').request
                as ConfirmPaymentSentRequest)
            .tradeId,
        't',
      );
      expect(
        (server.lastCall('ConfirmPaymentReceived').request
                as ConfirmPaymentReceivedRequest)
            .tradeId,
        't',
      );
      expect(
        (server.lastCall('CompleteTrade').request as CompleteTradeRequest)
            .tradeId,
        't',
      );
    });

    test('requests, confirms and declines trade cancellation', () async {
      server.unary<RequestCancelTradeRequest, RequestCancelTradeReply>(
        service: 'Trades',
        method: 'RequestCancelTrade',
        request: RequestCancelTradeRequest.fromBuffer,
        response: RequestCancelTradeReply.new,
        handler: (call, request) => RequestCancelTradeReply(),
      );
      server.unary<ConfirmCancelTradeRequest, ConfirmCancelTradeReply>(
        service: 'Trades',
        method: 'ConfirmCancelTrade',
        request: ConfirmCancelTradeRequest.fromBuffer,
        response: ConfirmCancelTradeReply.new,
        handler: (call, request) => ConfirmCancelTradeReply(),
      );
      server.unary<DeclineCancelTradeRequest, DeclineCancelTradeReply>(
        service: 'Trades',
        method: 'DeclineCancelTrade',
        request: DeclineCancelTradeRequest.fromBuffer,
        response: DeclineCancelTradeReply.new,
        handler: (call, request) => DeclineCancelTradeReply(),
      );

      await client.requestCancelTrade('t');
      await client.confirmCancelTrade('t');
      await client.declineCancelTrade('t');

      expect(
        (server.lastCall('RequestCancelTrade').request
                as RequestCancelTradeRequest)
            .tradeId,
        't',
      );
      expect(
        (server.lastCall('ConfirmCancelTrade').request
                as ConfirmCancelTradeRequest)
            .tradeId,
        't',
      );
      expect(
        (server.lastCall('DeclineCancelTrade').request
                as DeclineCancelTradeRequest)
            .tradeId,
        't',
      );
    });

    test('reads and sends trade chat messages', () async {
      server.unary<GetChatMessagesRequest, GetChatMessagesReply>(
        service: 'Trades',
        method: 'GetChatMessages',
        request: GetChatMessagesRequest.fromBuffer,
        response: GetChatMessagesReply.new,
        handler: (call, request) => GetChatMessagesReply(
          message: <ChatMessage>[
            ChatMessage(tradeId: request.tradeId, message: 'hi'),
          ],
        ),
      );
      server.unary<SendChatMessageRequest, SendChatMessageReply>(
        service: 'Trades',
        method: 'SendChatMessage',
        request: SendChatMessageRequest.fromBuffer,
        response: SendChatMessageReply.new,
        handler: (call, request) => SendChatMessageReply(),
      );

      final messages = await client.getChatMessages('t');
      expect(messages.single.message, 'hi');
      await client.sendChatMessage('t', 'hello');
      final request =
          server.lastCall('SendChatMessage').request as SendChatMessageRequest;
      expect(request.tradeId, 't');
      expect(request.message, 'hello');
    });
  });

  group('disputes', () {
    test('reads a dispute and all disputes', () async {
      server.unary<GetDisputeRequest, GetDisputeReply>(
        service: 'Disputes',
        method: 'GetDispute',
        request: GetDisputeRequest.fromBuffer,
        response: GetDisputeReply.new,
        handler: (call, request) => GetDisputeReply(
          dispute: Dispute(
            tradeId: request.tradeId,
            id: 'dispute-1',
          ),
        ),
      );
      server.unary<GetDisputesRequest, GetDisputesReply>(
        service: 'Disputes',
        method: 'GetDisputes',
        request: GetDisputesRequest.fromBuffer,
        response: GetDisputesReply.new,
        handler: (call, request) => GetDisputesReply(
          disputes: <Dispute>[Dispute(id: 'd1'), Dispute(id: 'd2')],
        ),
      );

      final dispute = await client.getDispute('t');
      expect(dispute.id, 'dispute-1');
      expect(dispute.tradeId, 't');
      expect(
        (server.lastCall('GetDispute').request as GetDisputeRequest).tradeId,
        't',
      );
      expect(await client.getDisputes(), hasLength(2));
    });

    test('missing dispute is an error', () async {
      server.unary<GetDisputeRequest, GetDisputeReply>(
        service: 'Disputes',
        method: 'GetDispute',
        request: GetDisputeRequest.fromBuffer,
        response: GetDisputeReply.new,
        handler: (call, request) => GetDisputeReply(),
      );
      expect(() => client.getDispute('t'), throwsA(isA<HavenoError>()));
    });

    test('opens a dispute', () async {
      server.unary<OpenDisputeRequest, OpenDisputeReply>(
        service: 'Disputes',
        method: 'OpenDispute',
        request: OpenDisputeRequest.fromBuffer,
        response: OpenDisputeReply.new,
        handler: (call, request) => OpenDisputeReply(),
      );
      await client.openDispute('t');
      expect(
        (server.lastCall('OpenDispute').request as OpenDisputeRequest).tradeId,
        't',
      );
    });

    test('resolves a dispute with and without a custom amount', () async {
      server.unary<ResolveDisputeRequest, ResolveDisputeReply>(
        service: 'Disputes',
        method: 'ResolveDispute',
        request: ResolveDisputeRequest.fromBuffer,
        response: ResolveDisputeReply.new,
        handler: (call, request) => ResolveDisputeReply(),
      );

      await client.resolveDispute(
        't',
        DisputeResult_Winner.BUYER,
        DisputeResult_Reason.SCAM,
        'summary',
      );
      var request =
          server.lastCall('ResolveDispute').request as ResolveDisputeRequest;
      expect(request.tradeId, 't');
      expect(request.winner, DisputeResult_Winner.BUYER);
      expect(request.reason, DisputeResult_Reason.SCAM);
      expect(request.summaryNotes, 'summary');
      expect(request.customPayoutAmount, Int64.ZERO);

      await client.resolveDispute(
        't2',
        DisputeResult_Winner.SELLER,
        DisputeResult_Reason.OTHER,
        'again',
        customWinnerAmount: BigInt.from(999),
      );
      request =
          server.lastCall('ResolveDispute').request as ResolveDisputeRequest;
      expect(request.customPayoutAmount, Int64(999));
    });

    test('sends a dispute chat message with attachments', () async {
      server.unary<SendDisputeChatMessageRequest, SendDisputeChatMessageReply>(
        service: 'Disputes',
        method: 'SendDisputeChatMessage',
        request: SendDisputeChatMessageRequest.fromBuffer,
        response: SendDisputeChatMessageReply.new,
        handler: (call, request) => SendDisputeChatMessageReply(),
      );

      await client.sendDisputeChatMessage(
        'd1',
        'evidence',
        <Attachment>[
          Attachment(fileName: 'proof.txt', bytes: <int>[1, 2, 3]),
        ],
      );
      final request = server.lastCall('SendDisputeChatMessage').request
          as SendDisputeChatMessageRequest;
      expect(request.disputeId, 'd1');
      expect(request.message, 'evidence');
      expect(request.attachments.single.fileName, 'proof.txt');
      expect(request.attachments.single.bytes, <int>[1, 2, 3]);
    });
  });

  group('error mapping', () {
    test('gRPC failures become HavenoError with status code and message',
        () async {
      server.unary<GetTradeRequest, GetTradeReply>(
        service: 'Trades',
        method: 'GetTrade',
        request: GetTradeRequest.fromBuffer,
        response: GetTradeReply.new,
        handler: (call, request) {
          throw GrpcError.notFound('trade not found');
        },
      );

      await expectLater(
        client.getTrade('missing'),
        throwsA(
          isA<HavenoError>()
              .having((e) => e.message, 'message', 'trade not found')
              .having((e) => e.code, 'code', StatusCode.notFound),
        ),
      );
    });

    test('unavailable daemon maps to HavenoError', () async {
      final other = await FakeDaemon.start();
      final deadPort = other.port;
      await other.stop();
      final deadClient = HavenoClient(
        'http://127.0.0.1:$deadPort',
        'secret',
        connectTimeout: const Duration(seconds: 1),
        callTimeout: const Duration(seconds: 2),
      );
      addTearDown(deadClient.close);

      await expectLater(
        deadClient.getVersion(),
        throwsA(
          isA<HavenoError>()
              .having((e) => e.code, 'code', StatusCode.unavailable),
        ),
      );
    });

    test('call timeout maps to deadlineExceeded', () async {
      final slowClient = clientFor(
        server,
        callTimeout: const Duration(milliseconds: 50),
      );
      addTearDown(slowClient.close);
      server.unary<GetVersionRequest, GetVersionReply>(
        service: 'GetVersion',
        method: 'GetVersion',
        request: GetVersionRequest.fromBuffer,
        response: GetVersionReply.new,
        handler: (call, request) async {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          return GetVersionReply(version: 'late');
        },
      );

      await expectLater(
        slowClient.getVersion(),
        throwsA(
          isA<HavenoError>()
              .having((e) => e.code, 'code', StatusCode.deadlineExceeded),
        ),
      );
    });
  });
}
