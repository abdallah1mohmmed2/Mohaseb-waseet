enum RoundingMode { halfUp, halfDown, bankers }

enum Payer { seller, customer, business }

class CalculationPolicy {
  const CalculationPolicy({
    this.feeRatePercent = 0,
    this.taxRatePercent = 0,
    this.feePayer = Payer.seller,
    this.taxPayer = Payer.seller,
    this.minimumFeeMinor = 0,
    this.maximumFeeMinor,
    this.roundingMode = RoundingMode.halfUp,
  });

  final int feeRatePercent;
  final int taxRatePercent;
  final Payer feePayer;
  final Payer taxPayer;
  final int minimumFeeMinor;
  final int? maximumFeeMinor;
  final RoundingMode roundingMode;
}

class SaleCalculation {
  const SaleCalculation({
    required this.quantity,
    required this.grossMinor,
    required this.feeMinor,
    required this.taxMinor,
    required this.netMinor,
  });

  final int quantity;
  final int grossMinor;
  final int feeMinor;
  final int taxMinor;
  final int netMinor;
}

abstract final class CalculationEngine {
  static SaleCalculation calculate({
    required int quantity,
    required int unitPriceMinor,
    required CalculationPolicy policy,
  }) {
    if (quantity <= 0) throw ArgumentError('الكمية يجب أن تكون أكبر من صفر');
    if (unitPriceMinor < 0) throw ArgumentError('السعر لا يمكن أن يكون سالبًا');

    final gross = quantity * unitPriceMinor;
    final fee = _rate(gross, policy.feeRatePercent, policy)
        .clamp(policy.minimumFeeMinor, policy.maximumFeeMinor ?? 1 << 62)
        .toInt();
    final tax = _rate(gross, policy.taxRatePercent, policy);

    var net = gross;
    if (policy.feePayer == Payer.seller) net -= fee;
    if (policy.taxPayer == Payer.seller) net -= tax;

    return SaleCalculation(
      quantity: quantity,
      grossMinor: gross,
      feeMinor: fee,
      taxMinor: tax,
      netMinor: net,
    );
  }

  static int _rate(int base, int rate, CalculationPolicy policy) {
    final numerator = base * rate;
    final quotient = numerator ~/ 100;
    final remainder = numerator % 100;
    if (remainder == 0) return quotient;
    if (policy.roundingMode == RoundingMode.halfUp && remainder >= 50)
      return quotient + 1;
    if (policy.roundingMode == RoundingMode.halfDown && remainder > 50)
      return quotient + 1;
    if (policy.roundingMode == RoundingMode.bankers && remainder > 50)
      return quotient + 1;
    if (policy.roundingMode == RoundingMode.bankers &&
        remainder == 50 &&
        quotient.isOdd) return quotient + 1;
    return quotient;
  }
}
