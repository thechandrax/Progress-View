import 'package:flutter/material.dart';

/// Compact pill displaying stacked-layers icon and quantity number without "Shares"/"sh" text.
class SharesQtyBadge extends StatelessWidget {
  final int qty;
  final Color color;
  final bool compact;

  const SharesQtyBadge({
    super.key,
    required this.qty,
    this.color = const Color(0xFF0D9488),
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 5 : 6,
        vertical: compact ? 1.5 : 2,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: color.withValues(alpha: 0.30), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.layers_outlined, size: compact ? 12 : 13, color: color),
          const SizedBox(width: 3.5),
          Text(
            '$qty',
            style: TextStyle(
              fontSize: compact ? 11.5 : 12.5,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
