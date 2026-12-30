import 'package:flutter/material.dart';
import 'package:localsend_app/gen/assets.gen.dart';

/// The NeuSend mark, slowly fading out and in while [animate] is true.
class NeuSendBreathingLogo extends StatefulWidget {
  final bool animate;
  final double size;

  const NeuSendBreathingLogo({required this.animate, required this.size});

  @override
  State<NeuSendBreathingLogo> createState() => _NeuSendBreathingLogoState();
}

class _NeuSendBreathingLogoState extends State<NeuSendBreathingLogo> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: const Duration(seconds: 3));
  late final _opacity = Tween(begin: 1.0, end: 0.6).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));

  @override
  void initState() {
    super.initState();
    _update();
  }

  @override
  void didUpdateWidget(NeuSendBreathingLogo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate != oldWidget.animate) {
      _update();
    }
  }

  void _update() {
    if (widget.animate) {
      _controller.repeat(reverse: true); // ignore: discarded_futures
    } else {
      // Still and fully visible.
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
    return FadeTransition(
      opacity: _opacity,
      child: Assets.img.logo512.image(width: widget.size, height: widget.size, filterQuality: FilterQuality.medium),
    );
  }
}
