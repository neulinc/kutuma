import 'package:flutter/material.dart';
import 'package:localsend_app/gen/assets.gen.dart';

/// The NeuSend logo with its name, in the variant that matches the theme.
class NeuSendWordmark extends StatelessWidget {
  final double width;

  const NeuSendWordmark({required this.width});

  @override
  Widget build(BuildContext context) {
    final image = Theme.of(context).brightness == Brightness.dark ? Assets.img.neusendLogoDark : Assets.img.neusendLogoLight;
    return image.image(width: width, semanticLabel: 'NeuSend', filterQuality: FilterQuality.medium);
  }
}
