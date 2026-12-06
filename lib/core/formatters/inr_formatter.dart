import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

final NumberFormat inrFormat =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);

final NumberFormat inrIntegerFormat =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

String formatInr(double value, {bool includeDecimals = true}) {
  return includeDecimals ? inrFormat.format(value) : inrIntegerFormat.format(value);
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
