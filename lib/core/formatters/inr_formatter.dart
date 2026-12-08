import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

final NumberFormat inrFormat =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);

final NumberFormat inrIntegerFormat =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

String formatInr(double value, {bool includeDecimals = true}) {
  return includeDecimals ? inrFormat.format(value) : inrIntegerFormat.format(value);
}

final NumberFormat usdFormat =
    NumberFormat.currency(locale: 'en_US', symbol: r'$', decimalDigits: 2);

final NumberFormat usdIntegerFormat =
    NumberFormat.currency(locale: 'en_US', symbol: r'$', decimalDigits: 0);

String formatUsd(double value, {bool includeDecimals = true}) {
  if (includeDecimals && value != 0 && value.abs() < 1.0) {
    final sign = value < 0 ? '-' : '';
    return '$sign\$${value.abs().toStringAsFixed(4)}';
  }
  return includeDecimals ? usdFormat.format(value) : usdIntegerFormat.format(value);
}

String formatCurrency(double value, {bool isUsd = false, bool includeDecimals = true}) {
  return isUsd
      ? formatUsd(value, includeDecimals: includeDecimals)
      : formatInr(value, includeDecimals: includeDecimals);
}

String formatPriceTag(double price, {bool isUsd = false}) {
  final sym = isUsd ? r'$' : '₹';
  if (isUsd && price > 0 && price < 1.0) {
    return '$sym${price.toStringAsFixed(4)}';
  }
  return '$sym${price.toStringAsFixed(2)}';
}

String formatTradeQty(double qty) {
  if ((qty - qty.roundToDouble()).abs() < 1e-6) {
    return qty.round().toString();
  }
  return qty
      .toStringAsFixed(6)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

String formatIndianNumber(num value) {
  final format = NumberFormat.decimalPattern('en_IN');
  return format.format(value);
}

String signedInr(double value, {bool includeDecimals = true}) {
  final formatted = formatInr(value.abs(), includeDecimals: includeDecimals);
  if (value > 0) return '+$formatted';
  if (value < 0) return '-$formatted';
  return formatted;
}

String compactInr(double value) {
  final absVal = value.abs();
  final sign = value < 0 ? '-' : '';
  if (absVal >= 10000000) {
    return '$sign₹${(absVal / 10000000).toStringAsFixed(2)} Cr';
  } else if (absVal >= 100000) {
    return '$sign₹${(absVal / 100000).toStringAsFixed(2)} L';
  } else if (absVal >= 1000) {
    return '$sign₹${(absVal / 1000).toStringAsFixed(1)} K';
  }
  return '$sign₹${absVal.toStringAsFixed(2)}';
}

Color pnlColor(double value, {bool isDark = false}) {
  if (value > 0) {
    return isDark ? const Color(0xFF00E676) : const Color(0xFF00875A);
  } else if (value < 0) {
    return isDark ? const Color(0xFFFF5252) : const Color(0xFFDE350B);
  }
  return Colors.grey.shade500;
}

class PnlBadge extends StatelessWidget {
  final double pnl;
  final double? pnlPct;
  final TextStyle? style;

  const PnlBadge({
    super.key,
    required this.pnl,
    this.pnlPct,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = pnlColor(pnl, isDark: isDark);
    final pctText = pnlPct == null ? '' : ' (${pnlPct! >= 0 ? '+' : ''}${pnlPct!.toStringAsFixed(2)}%)';

    return Text(
      '${signedInr(pnl)}$pctText',
      style: (style ?? const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))
          .copyWith(color: color),
    );
  }
}
