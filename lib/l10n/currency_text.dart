//
//  currency_text.dart
//
//  Telegram sends money in the smallest unit of a currency: 1950 with "USD" is
//  $19.50, 1950 with "JPY" is ¥1,950. Every price goes through here so the
//  same amount never reads differently on two screens.
//

import 'package:intl/intl.dart';

int currencyFractionDigits(String currency) {
  if (currency == 'XTR') return 0;
  try {
    return NumberFormat.simpleCurrency(name: currency).maximumFractionDigits;
  } catch (_) {
    return 2;
  }
}

String formatMinorCurrency(String currency, int amount) {
  // Telegram Stars.
  if (currency == 'XTR') return '⭐ $amount';
  final digits = currencyFractionDigits(currency);
  var divisor = 1;
  for (var i = 0; i < digits; i++) {
    divisor *= 10;
  }
  final major = amount / divisor;
  try {
    return NumberFormat.simpleCurrency(name: currency).format(major);
  } catch (_) {
    return '$currency ${major.toStringAsFixed(digits)}';
  }
}
