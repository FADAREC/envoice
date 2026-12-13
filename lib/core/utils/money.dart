import 'package:intl/intl.dart';

/// Hard caps for line items (stops accidental multi-trillion amounts).
const double kMaxLineQuantity = 100000;
const double kMaxUnitPrice = 50000000; // ₦50,000,000 per unit

/// Returns a short user-facing error, or null if qty and unit price are OK.
String? validateLineItem({
  required double quantity,
  required double unitPrice,
}) {
  if (quantity.isNaN || unitPrice.isNaN) {
    return 'Enter a valid quantity and unit price.';
  }
  if (quantity < 0 || quantity > kMaxLineQuantity) {
    return 'Quantity must be between 0 and ${kMaxLineQuantity.toStringAsFixed(0)}.';
  }
  if (unitPrice < 0 || unitPrice > kMaxUnitPrice) {
    final max = NumberFormat('#,##0').format(kMaxUnitPrice);
    return 'Unit price must be between 0 and ₦$max.';
  }
  return null;
}

String formatMoney(
  double amount, {
  String symbol = '₦',
  String locale = 'en_NG',
}) {
  final formatter = NumberFormat.currency(
    locale: locale,
    symbol: symbol,
    decimalDigits: 2,
  );
  return formatter.format(amount);
}

String formatMoneyCompact(double amount, {String symbol = '₦'}) {
  if (amount.abs() >= 1000000) {
    return '$symbol${(amount / 1000000).toStringAsFixed(1)}m';
  }
  if (amount.abs() >= 1000) {
    return '$symbol${(amount / 1000).toStringAsFixed(1)}k';
  }
  return formatMoney(amount, symbol: symbol);
}
