import 'package:decimal/decimal.dart';

import '../../../utils/value_formatter.dart';
import '../swap_screen_helpers.dart';

String formatLimitExecutionPriceText({
  required String limitPriceText,
  required String fallbackRateText,
  required String targetSymbol,
  required String quoteSymbol,
  required String priceSeparator,
}) {
  final limitPrice = parseDecimalAmount(limitPriceText);
  if (limitPrice <= Decimal.zero) return fallbackRateText;
  return '1 $targetSymbol $priceSeparator $limitPrice $quoteSymbol';
}

String formatLimitExecutionPriceUsdText({
  required String limitPriceText,
  required double Function(double amount) quoteToUsd,
}) {
  final limitPrice = parseDecimalAmount(limitPriceText);
  if (limitPrice <= Decimal.zero) {
    return ValueFormatter.formatCurrencyWithGrouping(Decimal.zero);
  }
  final limitPriceValue = double.tryParse(limitPrice.toString()) ?? 0.0;
  if (limitPriceValue <= 0) {
    return ValueFormatter.formatCurrencyWithGrouping(Decimal.zero);
  }
  final usdValue = quoteToUsd(limitPriceValue);
  if (usdValue <= 0) {
    return ValueFormatter.formatCurrencyWithGrouping(Decimal.zero);
  }
  return ValueFormatter.formatCurrencyWithGrouping(
    ValueFormatter.decimalFromNum(usdValue),
  );
}

String? computeLimitPriceDeviationLabel({
  required String limitPriceText,
  required double targetUsd,
  required double quoteUsd,
}) {
  final limitPrice = parseDecimalAmount(limitPriceText);
  if (limitPrice <= Decimal.zero) return null;
  final limitPriceValue = double.tryParse(limitPrice.toString()) ?? 0.0;
  if (limitPriceValue <= 0 || targetUsd <= 0 || quoteUsd <= 0) return null;
  final marketPrice = targetUsd / quoteUsd;
  if (marketPrice <= 0) return null;
  final deviation = ((limitPriceValue - marketPrice) / marketPrice) * 100;
  final sign = deviation >= 0 ? '+' : '';
  return '$sign${deviation.toStringAsFixed(1)}%';
}

({double adjustedPrice, String tokenPriceText})? computeAdjustedLimitPrice({
  required int percent,
  required double targetUsd,
  required double quoteUsd,
  required int quoteDecimals,
}) {
  if (targetUsd <= 0 || quoteUsd <= 0) return null;
  final marketPrice = targetUsd / quoteUsd;
  final adjusted = marketPrice * (1 + percent / 100.0);
  if (adjusted <= 0) return null;
  final displayDecimals = quoteDecimals > 6 ? 6 : quoteDecimals;
  return (
    adjustedPrice: adjusted,
    tokenPriceText: adjusted.toStringAsFixed(displayDecimals),
  );
}

String? computeTokenPriceFromUsdInput({
  required String usdText,
  required double quoteUsd,
  required int quoteDecimals,
}) {
  final displayValue =
      Decimal.tryParse(usdText.replaceAll(',', '')) ?? Decimal.zero;
  if (displayValue <= Decimal.zero || quoteUsd <= 0) return null;
  final usdValue = ValueFormatter.doubleFromDecimal(
    ValueFormatter.convertToUsdDecimal(displayValue),
  );
  final tokenPrice = usdValue / quoteUsd;
  final displayDecimals = quoteDecimals > 6 ? 6 : quoteDecimals;
  return tokenPrice.toStringAsFixed(displayDecimals);
}

String formatLimitUsdFieldText({
  required double tokenPrice,
  required double quoteUsd,
}) {
  if (quoteUsd <= 0) return '';
  final usdValue = tokenPrice * quoteUsd;
  return ValueFormatter.formatPlainFiatFromUsd(
    ValueFormatter.decimalFromNum(usdValue),
    trimTrailingZeros: false,
  );
}
