import 'dart:math';

import 'package:flutter/material.dart';
import 'package:localsend_app/config/theme.dart';
import 'package:localsend_app/gen/assets.gen.dart';

/// The NeuSend mark, with thin rings slowly expanding from it while [animate] is true.
///
/// The rings stay inside the widget, which has the same size with and without them.
class NeuSendPulseLogo extends StatefulWidget {
  static const size = 168.0;
  static const logoSize = 96.0;

  final bool animate;

  const NeuSendPulseLogo({required this.animate});

  @override
  State<NeuSendPulseLogo> createState() => _NeuSendPulseLogoState();
}

class _NeuSendPulseLogoState extends State<NeuSendPulseLogo> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 4800));

  @override
  void initState() {
    super.initState();
    _update();
  }

  @override
  void didUpdateWidget(NeuSendPulseLogo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate != oldWidget.animate) {
      _update();
    }
  }

  void _update() {
    if (widget.animate) {
      _controller.repeat(); // ignore: discarded_futures
    } else {
      _controller.reset();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = NeuSendColors.of(Theme.of(context).brightness).mutedText;
    return SizedBox.square(
      dimension: NeuSendPulseLogo.size,
      // Only this box is repainted while the rings move.
      child: RepaintBoundary(
        child: CustomPaint(
          painter: widget.animate ? _RingPainter(progress: _controller, color: color) : null,
          child: Center(
            child: Assets.img.logo512.image(
              width: NeuSendPulseLogo.logoSize,
              height: NeuSendPulseLogo.logoSize,
              filterQuality: FilterQuality.medium,
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  static const _rings = 3;
  static const _startRadius = 52.0;
  static const _maxOpacity = 0.35;

  final Animation<double> progress;
  final Color color;

  _RingPainter({required this.progress, required this.color}) : super(repaint: progress);

  @override
  void paint(Canvas canvas, Size size) {
    final endRadius = size.shortestSide / 2 - 1;
    for (var i = 0; i < _rings; i++) {
      final t = (progress.value + i / _rings) % 1;
      // Fades in quickly, so that a new ring does not pop up, then fades away while expanding.
      final opacity = _maxOpacity * min(1.0, t * 6) * (1 - t);
      canvas.drawCircle(
        size.center(Offset.zero),
        _startRadius + (endRadius - _startRadius) * t,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = color.withValues(alpha: opacity),
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) => oldDelegate.color != color || oldDelegate.progress != progress;
}
