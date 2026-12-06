import 'dart:io';
import 'package:flutter/material.dart';

/// Displays single-line text; if wider than its slot, smoothly scrolls left-to-right so full text is readable without overwriting adjacent columns.
class MarqueeText extends StatefulWidget {
  final String text;
  final TextStyle style;
  final TextAlign textAlign;
  final double speedPxPerSec;

  const MarqueeText({
    super.key,
    required this.text,
    required this.style,
    this.textAlign = TextAlign.left,
    this.speedPxPerSec = 26.0,
  });

  @override
  State<MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<MarqueeText>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  double _overflowPx = 0.0;

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text || oldWidget.style != widget.style) {
      _overflowPx = 0.0;
      _controller?.stop();
    }
  }

  void _syncAnimation(double overflowPx) {
    final isTest = Platform.environment.containsKey('FLUTTER_TEST');
    if (isTest || overflowPx <= 1.0) {
      if (_controller != null && _controller!.isAnimating) {
        _controller!.stop();
        _controller!.value = 0.0;
      }
      _overflowPx = 0.0;
      return;
    }

    if ((overflowPx - _overflowPx).abs() < 1.0 &&
        _controller != null &&
        _controller!.isAnimating) {
      return;
    }

    _overflowPx = overflowPx;
    final scrollMs = ((overflowPx / widget.speedPxPerSec) * 1000).round().clamp(1400, 9000);
    _controller ??= AnimationController(vsync: this);
    _controller!.duration = Duration(milliseconds: scrollMs + 1400);
    if (!_controller!.isAnimating) {
      _controller!.repeat(reverse: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth || constraints.maxWidth <= 0) {
          return Text(
            widget.text,
            style: widget.style,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: widget.textAlign,
          );
        }

        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: widget.style),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();

        final textWidth = painter.width;
        final maxW = constraints.maxWidth;
        final overflow = textWidth - maxW;

        if (overflow <= 1.0) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _syncAnimation(0.0);
          });
          return Text(
            widget.text,
            style: widget.style,
            maxLines: 1,
            textAlign: widget.textAlign,
          );
        }

        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _syncAnimation(overflow);
        });

        final ctrl = _controller;
        return ClipRect(
          child: SizedBox(
            width: maxW,
            child: ctrl == null
                ? Text(
                    widget.text,
                    style: widget.style,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.clip,
                  )
                : AnimatedBuilder(
                    animation: ctrl,
                    builder: (context, child) {
                      // Pause briefly at start & end of ping-pong travel
                      final t = ((ctrl.value - 0.14) / 0.72).clamp(0.0, 1.0);
                      final dx = -overflow * t;
                      return Transform.translate(
                        offset: Offset(dx, 0),
                        child: child,
                      );
                    },
                    child: Text(
                      widget.text,
                      style: widget.style,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.visible,
                    ),
                  ),
          ),
        );
      },
    );
  }
}
