import 'package:flutter/material.dart';
import 'package:localsend_app/gen/assets.gen.dart';

/// The Kutuma logo with its name, in the variant that matches the theme.
class KutumaWordmark extends StatelessWidget {
  final double width;

  const KutumaWordmark({required this.width});

  @override
  Widget build(BuildContext context) {
    final image = Theme.of(context).brightness == Brightness.dark ? Assets.img.kutumaLogoDark : Assets.img.kutumaLogoLight;
    return image.image(width: width, semanticLabel: 'Kutuma', filterQuality: FilterQuality.medium);
  }
}
