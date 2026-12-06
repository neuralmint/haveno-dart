import 'protobuf/pb.pbenum.dart';

/// Configuration to post or clone an offer.
///
/// Mirrors `PostOfferConfig` from haveno-ts.
class PostOfferConfig {
  const PostOfferConfig({
    this.direction,
    this.amount,
    this.minAmount,
    this.assetCode,
    this.paymentAccountId,
    this.securityDepositPct,
    this.price,
    this.marketPriceMarginPct,
    this.triggerPrice,
    this.reserveExactAmount,
    this.isPrivateOffer,
    this.buyerAsTakerWithoutDeposit,
    this.requireSignedTaker,
    this.extraInfo,
    this.sourceOfferId,
  });

  /// Whether the maker buys or sells XMR. Defaults to buy on the daemon.
  final OfferDirection? direction;

  /// Amount of XMR to trade, in atomic units.
  final BigInt? amount;

  /// Minimum amount to trade, in atomic units. Defaults to [amount].
  final BigInt? minAmount;

  /// Counter asset code to trade for XMR.
  final String? assetCode;

  /// Payment account id.
  final String? paymentAccountId;

  /// Security deposit as a percentage of the trade amount for buyer and seller.
  final double? securityDepositPct;

  /// Fixed trade price. When omitted the offer uses the market price.
  final double? price;

  /// Percentage from market price to accept when using a market based price.
  final double? marketPriceMarginPct;

  /// Price at which the offer is removed.
  final double? triggerPrice;

  /// Reserve the exact amount needed for the offer.
  final bool? reserveExactAmount;

  /// Whether the offer is private.
  final bool? isPrivateOffer;

  /// Waive the buyer-as-taker security deposit and fee.
  final bool? buyerAsTakerWithoutDeposit;

  /// Require takers to have a signed payment account.
  final bool? requireSignedTaker;

  /// Extra information included with the offer.
  final String? extraInfo;

  /// Clone this source offer, sharing its reserved funds.
  final String? sourceOfferId;
}

/// Configuration to edit an offer.
///
/// Mirrors `EditOfferConfig` from haveno-ts.
class EditOfferConfig {
  const EditOfferConfig({
    required this.offerId,
    this.assetCode,
    this.paymentAccountId,
    this.price,
    this.marketPriceMarginPct,
    this.triggerPrice,
    this.extraInfo,
  });

  /// Id of the offer to edit.
  final String offerId;

  /// Counter asset code, defaults to the existing one.
  final String? assetCode;

  /// Payment account id, defaults to the existing one.
  final String? paymentAccountId;

  /// Fixed trade price. When omitted the offer uses the market price.
  final double? price;

  /// Percentage from market price to accept when using a market based price.
  final double? marketPriceMarginPct;

  /// Price at which the offer is removed.
  final double? triggerPrice;

  /// Extra information. An omitted value clears existing extra information.
  final String? extraInfo;
}
