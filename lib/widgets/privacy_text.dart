import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/portfolio_providers.dart';

class PrivacyText extends ConsumerWidget {
  final String text;
  final TextStyle? style;
  final String mask;

  const PrivacyText(
    this.text, {
    super.key,
    this.style,
    this.mask = '₹ ••••••',
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isPrivate = ref.watch(privacyModeProvider);
    return Text(
      isPrivate ? mask : text,
      style: style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}
